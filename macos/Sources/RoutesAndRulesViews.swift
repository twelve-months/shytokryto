// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import Network
import SwiftUI

struct AddRuleModalOverlayContent: View {
    @ObservedObject var model: AppState
    @ObservedObject var store: ConfigStore
    @ObservedObject var holder: MainNavHolder
    let activeTab: RulesTab
    let tabTitle: String
    @Binding var isPresented: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color.black.opacity(colorScheme == .dark ? 0.48 : 0.26)
                .contentShape(Rectangle())
                .onTapGesture {
                    isPresented = false
                }

            AddRuleSheetView(
                model: model,
                store: store,
                holder: holder,
                activeTab: activeTab,
                tabTitle: tabTitle,
                isPresented: $isPresented
            )
            .id("\(holder.editingGame?.id.uuidString ?? "new")-\(holder.editingRule?.id.uuidString ?? "new")-\(activeTab.rawValue)")
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.6)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.45 : 0.20), radius: 26, x: 0, y: 12)
            .onTapGesture {}
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}


private struct RouteBadgePill: View {
    let badge: PingDisplay

    var body: some View {
        Text(badge.text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(badge.tone == .red ? StatusPalette.red : .secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(
                (badge.tone == .red ? StatusPalette.red.opacity(0.14) : Color.primary.opacity(0.08)),
                in: Capsule(style: .continuous)
            )
            .fixedSize()
    }
}

private struct FallbackPillView: View {
    let label: String
    let popoverTitle: String
    let message: String

    @State private var showInfo: Bool = false
    @State private var isHovered: Bool = false
    @State private var closedAt: Date = .distantPast

    var body: some View {
        Button {
            if showInfo {
                showInfo = false
            } else if Date().timeIntervalSince(closedAt) > 0.25 {
                showInfo = true
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 9.5, weight: .semibold))
                    .accessibilityHidden(true)
                Text(label)
                    .font(.caption2.weight(.medium))
            }
            .foregroundStyle(StatusPalette.amber)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(
                StatusPalette.amber.opacity((showInfo || isHovered) ? 0.22 : 0.14),
                in: Capsule(style: .continuous)
            )
            .fixedSize()
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(popoverTitle)
        .onChange(of: showInfo) { oldVal, newVal in
            if oldVal && !newVal {
                closedAt = Date()
            }
        }
        .popover(isPresented: $showInfo, arrowEdge: .bottom) {
            PeelInfoPopoverContent(title: popoverTitle, message: message)
        }
    }
}

private struct RouteNameWithFlagView: View {
    let title: String
    var detailTitle: String? = nil
    var flagCode: String? = nil
    var badges: [PingDisplay] = []
    var exitTitle: String? = nil
    var exitFlagCode: String? = nil
    var fallbackPill: (label: String, title: String, message: String)? = nil
    var dimmed: Bool = false
    var secondaryStyle: Bool = false
    var allowWrap: Bool = false
    var prefixTitleWidth: CGFloat? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let det = detailTitle, !det.isEmpty {
                if let pw = prefixTitleWidth {
                    Text(title)
                        .font(.callout)
                        .foregroundStyle(dimmed ? .tertiary : .primary)
                        .lineLimit(1)
                        .frame(width: pw, alignment: .leading)
                } else {
                    Text(title)
                        .font(.callout)
                        .foregroundStyle(dimmed ? .tertiary : .primary)
                        .lineLimit(1)
                        .layoutPriority(1)
                        .modifier(FixedHorizontalModifier(active: allowWrap))
                }
                if let code = flagCode {
                    FlagpackIconView(code: code)
                }
                Text(det)
                    .font(.callout)
                    .foregroundStyle(dimmed ? .tertiary : .secondary)
                    .lineLimit(1)
                    .modifier(FixedHorizontalModifier(active: allowWrap))
            } else {
                if let code = flagCode {
                    FlagpackIconView(code: code)
                }
                if !title.isEmpty {
                    Text(title)
                        .font(.callout)
                        .foregroundStyle(dimmed ? .tertiary : (secondaryStyle ? .secondary : .primary))
                        .lineLimit(1)
                        .modifier(FixedHorizontalModifier(active: allowWrap))
                }
            }
            ForEach(Array(badges.enumerated()), id: \.offset) { _, b in
                RouteBadgePill(badge: b)
            }
            if let ex = exitTitle, !ex.isEmpty {
                Text("→")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                if let eCode = exitFlagCode, !eCode.isEmpty {
                    FlagpackIconView(code: eCode)
                }
                Text(ex)
                    .font(.callout)
                    .foregroundStyle(dimmed ? .tertiary : (secondaryStyle ? .secondary : .primary))
                    .lineLimit(1)
                    .layoutPriority(1)
                    .modifier(FixedHorizontalModifier(active: allowWrap))
            }
            if let fb = fallbackPill {
                FallbackPillView(label: fb.label, popoverTitle: fb.title, message: fb.message)
            }
        }
    }
}

private struct FixedHorizontalModifier: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        if active {
            content.fixedSize(horizontal: true, vertical: false)
        } else {
            content.truncationMode(.tail)
        }
    }
}

private struct PingQualityView: View {
    let ping: PingDisplay?
    var isDirect: Bool = false
    var isMeasuring: Bool = false
    let lang: AppLang
    var interactiveInfo: Bool = false
    var errorTitle: String? = nil
    var errorMessage: String? = nil

    @State private var showErrorInfo: Bool = false
    @State private var errorHovered: Bool = false
    @State private var closedAt: Date = .distantPast

    var body: some View {
        HStack(spacing: 8) {
            if let p = ping {
                if p.colorDelay < 0 {
                    if p.text != "✕" && !p.text.isEmpty {
                        Text(p.text)
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(StatusPalette.red)
                    }
                    if interactiveInfo {
                        Button {
                            if showErrorInfo {
                                showErrorInfo = false
                            } else if Date().timeIntervalSince(closedAt) > 0.25 {
                                showErrorInfo = true
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(StatusPalette.red.opacity(errorHovered || showErrorInfo ? 1.0 : 0.88))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .onHover { errorHovered = $0 }
                        .accessibilityLabel(errorTitle ?? L(lang, "Узел не отвечает", "Node Unreachable"))
                        .onChange(of: showErrorInfo) { oldVal, newVal in
                            if oldVal && !newVal {
                                closedAt = Date()
                            }
                        }
                        .popover(isPresented: $showErrorInfo, arrowEdge: .bottom) {
                            PeelInfoPopoverContent(
                                title: errorTitle ?? L(lang, "Узел не отвечает", "Node Unreachable"),
                                message: errorMessage ?? L(lang, "Проверка задержки завершилась ошибкой или таймаутом. Выбери другой узел или проверь соединение.", "Latency check timed out or failed. Choose another node or check your connection.")
                            )
                        }
                    } else {
                        Image(systemName: "xmark.circle.fill")
                            .font(.callout)
                            .foregroundStyle(StatusPalette.red)
                    }
                } else if p.colorDelay > 0 {
                    Text(p.text)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                    PingBarsView(delay: p.colorDelay, large: interactiveInfo)
                }
            } else if isDirect {
                Text("—")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .help(L(lang, "Прямое соединение без прокси", "Direct connection (no proxy)"))
            } else if isMeasuring {
                SmallSpinnerView(size: 12)
                    .help(L(lang, "Замеряю задержку…", "Measuring latency…"))
            } else {
                Text("—")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .help(L(lang, "Пинг не замерен — нажми «Замерить пинги»", "Latency not measured — click Measure Pings"))
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

private let presetTrailingColumnWidth: CGFloat = 292

private struct AutoNodeRouteRow: View {
    @ObservedObject var model: AppState
    var icon: String = "network"
    var leadingFlagCode: String? = nil
    let title: String
    var subtitle: String? = nil
    var infoPopover: (title: String, message: String)? = nil
    var fallbackTooltip: String? = nil
    let resolvedLeaf: String
    var flagCode: String? = nil
    var badges: [PingDisplay] = []
    var exitLeaf: String? = nil
    var exitFlagCode: String? = nil
    let pingDisplay: PingDisplay?
    var isDirect: Bool = false
    let isMeasuring: Bool
    var flexibleTitleWidth: Bool = false
    var secondaryDetailStyle: Bool = false
    var errorTitle: String? = nil
    var errorMessage: String? = nil

    @ViewBuilder
    private var compactTitleLabel: some View {
        let base = HStack(spacing: 10) {
            if let lfc = leadingFlagCode, !lfc.isEmpty {
                FlagpackIconView(code: lfc)
                    .frame(width: 18)
            } else {
                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
            }
            Text(title)
                .font(.body)
                .lineLimit(1)
        }
        if flexibleTitleWidth {
            base
                .frame(minWidth: 152, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
        } else {
            base
                .frame(width: 152, alignment: .leading)
        }
    }

    var body: some View {
        if let sub = subtitle, !sub.isEmpty {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if let lfc = leadingFlagCode, !lfc.isEmpty {
                            FlagpackIconView(code: lfc)
                                .frame(width: 18)
                        } else {
                            Image(systemName: icon)
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .frame(width: 18)
                        }
                        Text(title)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                        if let info = infoPopover {
                            PeelInfoButton(title: info.title, message: info.message)
                        }
                    }

                    Text(sub)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .trailing, spacing: 5) {
                        RouteNameWithFlagView(
                            title: resolvedLeaf,
                            flagCode: flagCode,
                            badges: badges,
                            exitTitle: exitLeaf,
                            exitFlagCode: exitFlagCode,
                            fallbackPill: fallbackTooltip.map { (model.tr("Резерв", "Fallback"), model.tr("Авторезерв", "Auto-Failover"), $0) },
                            secondaryStyle: secondaryDetailStyle
                        )

                        PingQualityView(
                            ping: pingDisplay,
                            isDirect: isDirect,
                            isMeasuring: isMeasuring,
                            lang: model.lang,
                            interactiveInfo: true,
                            errorTitle: errorTitle,
                            errorMessage: errorMessage
                        )
                    }
                    .frame(width: presetTrailingColumnWidth, alignment: .trailing)

                    Color.clear
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
        } else {
            HStack(spacing: 10) {
                compactTitleLabel

                RouteNameWithFlagView(
                    title: resolvedLeaf,
                    flagCode: flagCode,
                    badges: badges,
                    exitTitle: exitLeaf,
                    exitFlagCode: exitFlagCode,
                    fallbackPill: fallbackTooltip.map { (model.tr("Резерв", "Fallback"), model.tr("Авторезерв", "Auto-Failover"), $0) },
                    secondaryStyle: secondaryDetailStyle
                )
                .frame(maxWidth: .infinity, alignment: .leading)

                PingQualityView(
                    ping: pingDisplay,
                    isDirect: isDirect,
                    isMeasuring: isMeasuring,
                    lang: model.lang,
                    interactiveInfo: true,
                    errorTitle: errorTitle,
                    errorMessage: errorMessage
                )

                Color.clear
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
    }
}

private struct ChevronCircleButtonStyle: ButtonStyle {
    let disabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, disabled: disabled)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let disabled: Bool
        @State private var isHovered: Bool = false

        var body: some View {
            configuration.label
                .background {
                    if !disabled {
                        Circle()
                            .fill(
                                configuration.isPressed
                                    ? Color.primary.opacity(0.14)
                                    : (isHovered ? Color.primary.opacity(0.08) : Color.clear)
                            )
                    }
                }
                .contentShape(Circle())
                .scaleEffect((!disabled && configuration.isPressed) ? 0.94 : 1.0)
                .animation(.easeOut(duration: 0.11), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.11), value: isHovered)
                .onHover { isHovered = $0 }
        }
    }
}

private struct RoutePickerRow: View {
    @ObservedObject var model: AppState
    let icon: String
    var leadingFlagCode: String? = nil
    let title: String
    var popoverId: String = ""
    var subtitle: String? = nil
    var infoPopover: (title: String, message: String)? = nil
    var fallbackTooltip: String? = nil
    var warnFailedChainNodes: Bool = false
    let selected: String
    var selectedTitle: String? = nil
    var selectedDetail: String? = nil
    var selectedFlagCode: String? = nil
    var selectedBadges: [PingDisplay] = []
    var pingDisplay: PingDisplay? = nil
    var isMeasuring: Bool = false
    var errorTitle: String? = nil
    var errorMessage: String? = nil
    let sections: [MenuSection]
    let disabled: Bool
    let onSelect: (String) -> Void

    @State private var showPopover: Bool = false
    @State private var hoveredOption: String? = nil
    @State private var popoverClosedAt: Date = .distantPast

    private var effectivePopoverId: String {
        popoverId.isEmpty ? title : popoverId
    }

    private static let widthCacheLock = NSLock()
    private static var prefixWidthCache: [Int: CGFloat] = [:]
    private static var popoverWidthCache: [Int: CGFloat] = [:]

    private func maxPrefixTitleWidth(for sec: MenuSection) -> CGFloat? {
        let withDetail = sec.items.filter { !($0.detailTitle ?? "").isEmpty }
        guard withDetail.count > 1 else { return nil }
        var hasher = Hasher()
        for item in withDetail {
            hasher.combine(item.displayTitle)
        }
        let key = hasher.finalize()
        Self.widthCacheLock.lock()
        if let cached = Self.prefixWidthCache[key] {
            Self.widthCacheLock.unlock()
            return cached > 0 ? cached : nil
        }
        Self.widthCacheLock.unlock()
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let maxW = withDetail.map {
            ceil(($0.displayTitle as NSString).size(withAttributes: [.font: font]).width)
        }.max() ?? 0
        let res = maxW > 0 ? maxW + 4 : 0
        Self.widthCacheLock.lock()
        if Self.prefixWidthCache.count > 256 { Self.prefixWidthCache.removeAll() }
        Self.prefixWidthCache[key] = res
        Self.widthCacheLock.unlock()
        return res > 0 ? res : nil
    }

    private var dynamicPopoverWidth: CGFloat {
        var hasher = Hasher()
        hasher.combine(warnFailedChainNodes)
        hasher.combine(model.lang)
        for sec in sections {
            hasher.combine(sec.header ?? "")
            for opt in sec.items {
                hasher.combine(opt.rawValue)
                hasher.combine(opt.displayTitle)
                hasher.combine(opt.detailTitle ?? "")
                hasher.combine(opt.flagCode ?? "")
                for b in opt.secondaryBadges { hasher.combine(b.text) }
                hasher.combine(opt.pingDisplay?.text ?? "")
                hasher.combine(opt.pingDisplay?.colorDelay ?? 0)
                if warnFailedChainNodes && model.chainFailedNodes.contains(opt.rawValue) {
                    hasher.combine(1)
                }
            }
        }
        let cacheKey = hasher.finalize()
        Self.widthCacheLock.lock()
        if let cached = Self.popoverWidthCache[cacheKey] {
            Self.widthCacheLock.unlock()
            return cached
        }
        Self.widthCacheLock.unlock()

        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let smallFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        func textW(_ s: String, f: NSFont = font) -> CGFloat {
            (s as NSString).size(withAttributes: [.font: f]).width
        }
        var maxW: CGFloat = 300
        for sec in sections {
            if let hdr = sec.header, !hdr.isEmpty {
                maxW = max(maxW, textW(hdr, f: smallFont) + 48)
            }
            let secPrefixW = maxPrefixTitleWidth(for: sec)
            for opt in sec.items {
                var w: CGFloat = 14 + 8 // checkmark + spacing
                if opt.flagCode != nil { w += 18 + 6 }
                if let det = opt.detailTitle, !det.isEmpty {
                    w += max(textW(opt.displayTitle), secPrefixW ?? 0)
                    w += 6 + textW(det)
                } else {
                    w += textW(opt.displayTitle)
                }
                for b in opt.secondaryBadges {
                    w += 6 + textW(b.text, f: smallFont) + 14
                }
                if warnFailedChainNodes && model.chainFailedNodes.contains(opt.rawValue) && !opt.secondaryBadges.contains(where: { $0.text.hasPrefix("✕ ") }) {
                    w += 6 + textW(model.tr("цепочка ✕", "chain ✕"), f: smallFont) + 14
                }
                let pingW: CGFloat = {
                    if let p = opt.pingDisplay, p.colorDelay > 0 {
                        return textW(p.text) + 8 + 14
                    } else if let p = opt.pingDisplay, p.colorDelay < 0 {
                        return (p.text != "✕" && !p.text.isEmpty ? textW(p.text) + 8 : 0) + 16
                    }
                    return 22
                }()
                w += 22 + pingW + 24 + 18 // min gap + ping + row padding + popover margins/scrollbar
                maxW = max(maxW, w)
            }
        }
        let result = min(max(300, ceil(maxW)), 640)
        Self.widthCacheLock.lock()
        if Self.popoverWidthCache.count > 256 { Self.popoverWidthCache.removeAll() }
        Self.popoverWidthCache[cacheKey] = result
        Self.widthCacheLock.unlock()
        return result
    }

    @ViewBuilder
    private var compactTitleLabel: some View {
        let base = HStack(spacing: 10) {
            if let lfc = leadingFlagCode, !lfc.isEmpty {
                FlagpackIconView(code: lfc)
                    .frame(width: 18)
            } else if !icon.isEmpty {
                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
            }
            Text(title)
                .font(.body)
                .lineLimit(1)
        }
        base
            .frame(width: 152, alignment: .leading)
    }

    private var chevronControl: some View {
        Button {
            guard !disabled else { return }
            if showPopover {
                showPopover = false
            } else if Date().timeIntervalSince(popoverClosedAt) > 0.22 {
                showPopover = true
            }
        } label: {
            Image(systemName: "chevron.up.chevron.down")
                .resizable()
                .scaledToFit()
                .fontWeight(.semibold)
                .frame(width: 10, height: 12)
                .foregroundStyle(disabled ? Color.secondary.opacity(0.4) : Color.primary.opacity(0.78))
                .frame(width: 28, height: 28)
        }
        .buttonStyle(ChevronCircleButtonStyle(disabled: disabled))
        .disabled(disabled)
        .help(model.tr("Выбрать маршрут", "Select Route"))
        .accessibilityLabel(model.tr("Выбрать маршрут для \(title)", "Select route for \(title)"))
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            let totalRows = sections.reduce(0) { $0 + $1.items.count + (($1.header?.isEmpty == false) ? 1 : 0) }
            let optionsBody = VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(sections.enumerated()), id: \.offset) { idx, sec in
                    if idx > 0 {
                        Divider()
                            .padding(.vertical, 4)
                    }
                    if let hdr = sec.header, !hdr.isEmpty {
                        Text(hdr)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.top, idx == 0 ? 2 : 4)
                            .padding(.bottom, 2)
                    }
                    let secPrefixW = maxPrefixTitleWidth(for: sec)
                    ForEach(sec.items, id: \.rawValue) { opt in
                        let isCurrent = (opt.rawValue == selected)
                        Button {
                            onSelect(opt.rawValue)
                            showPopover = false
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .opacity(isCurrent ? 1 : 0)
                                    .frame(width: 14)
                                RouteNameWithFlagView(
                                    title: opt.displayTitle,
                                    detailTitle: opt.detailTitle,
                                    flagCode: opt.flagCode,
                                    badges: opt.secondaryBadges,
                                    allowWrap: true,
                                    prefixTitleWidth: secPrefixW
                                )
                                Spacer(minLength: 16)
                                if warnFailedChainNodes && model.chainFailedNodes.contains(opt.rawValue) && !opt.secondaryBadges.contains(where: { $0.text.hasPrefix("✕ ") }) {
                                    Text(model.tr("цепочка ✕", "chain ✕"))
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(StatusPalette.amber)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(StatusPalette.amber.opacity(0.14), in: Capsule(style: .continuous))
                                        .fixedSize()
                                }
                                PingQualityView(
                                    ping: opt.pingDisplay,
                                    isDirect: opt.rawValue == "DIRECT" || opt.rawValue == "REJECT",
                                    isMeasuring: isMeasuring,
                                    lang: model.lang
                                )
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(
                                        isCurrent
                                            ? Color.accentColor.opacity(0.14)
                                            : (hoveredOption == opt.rawValue ? Color.primary.opacity(0.07) : Color.clear)
                                    )
                            )
                            .contentShape(Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            hoveredOption = hovering ? opt.rawValue : (hoveredOption == opt.rawValue ? nil : hoveredOption)
                        }
                    }
                }
            }
            .padding(6)

            Group {
                if totalRows > 14 {
                    ScrollView {
                        optionsBody
                    }
                    .frame(width: dynamicPopoverWidth)
                    .frame(maxHeight: 420)
                } else {
                    optionsBody
                        .frame(width: dynamicPopoverWidth)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    var body: some View {
        Group {
            if let sub = subtitle, !sub.isEmpty {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            if let lfc = leadingFlagCode, !lfc.isEmpty {
                                FlagpackIconView(code: lfc)
                                    .frame(width: 18)
                            } else if !icon.isEmpty {
                                Image(systemName: icon)
                                    .font(.body)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 18)
                            }
                            Text(title)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            if let info = infoPopover {
                                PeelInfoButton(title: info.title, message: info.message)
                            }
                        }

                        Text(sub)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .trailing, spacing: 5) {
                            RouteNameWithFlagView(
                                title: selectedTitle ?? model.localizedGroupName(selected),
                                detailTitle: selectedDetail,
                                flagCode: selectedFlagCode,
                                badges: selectedBadges,
                                fallbackPill: fallbackTooltip.map { (model.tr("Резерв", "Fallback"), model.tr("Авторезерв", "Auto-Failover"), $0) },
                                dimmed: disabled
                            )

                            PingQualityView(
                                ping: pingDisplay,
                                isDirect: selected == "DIRECT" || selected == "REJECT",
                                isMeasuring: isMeasuring,
                                lang: model.lang,
                                interactiveInfo: true,
                                errorTitle: errorTitle,
                                errorMessage: errorMessage
                            )
                        }
                        .frame(width: presetTrailingColumnWidth, alignment: .trailing)

                        chevronControl
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
            } else {
                HStack(spacing: 10) {
                    compactTitleLabel

                    RouteNameWithFlagView(
                        title: selectedTitle ?? model.localizedGroupName(selected),
                        detailTitle: selectedDetail,
                        flagCode: selectedFlagCode,
                        badges: selectedBadges,
                        fallbackPill: fallbackTooltip.map { (model.tr("Резерв", "Fallback"), model.tr("Авторезерв", "Auto-Failover"), $0) },
                        dimmed: disabled
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)

                    PingQualityView(
                        ping: pingDisplay,
                        isDirect: selected == "DIRECT" || selected == "REJECT",
                        isMeasuring: isMeasuring,
                        lang: model.lang,
                        interactiveInfo: true,
                        errorTitle: errorTitle,
                        errorMessage: errorMessage
                    )

                    chevronControl
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
        }
        .onChange(of: showPopover) { oldVal, newVal in
            if oldVal && !newVal {
                popoverClosedAt = Date()
            }
            model.setRoutePopoverOpen(id: effectivePopoverId, isOpen: newVal)
        }
        .onDisappear {
            model.setRoutePopoverOpen(id: effectivePopoverId, isOpen: false)
        }
    }
}

// MARK: - 2. Unified Routes (Live Switch + Default Routes, 3 Sections, Mode-Aware & Non-Destructive)
struct RoutesUnifiedView: View {
    @ObservedObject var model: AppState
    @ObservedObject var store: ConfigStore
    @ObservedObject var vps: VPSMonitor
    @ObservedObject var holder: MainNavHolder

    private var selectedProfile: RoutingProfile {
        store.config.selectedProfile
    }

    private var destinationRawNames: [String] {
        var list = ["🌍 Мир"]
        for dc in selectedProfile.normalizedDirections {
            if let cat = ConfigStore.categoryTag(forDirection: dc) {
                list.append(cat)
            }
        }
        return list
    }
    private let ruleRawNames = ["🎮 Игры", "🔔 Push", "🧲 Торренты", "⭐ Исключения"]

    private var orderedAllRuleRawNames: [String] {
        destinationRawNames + ruleRawNames
    }

    private func offlineTorrentMenuSections(for prof: RoutingProfile) -> [MenuSection] {
        let activeMode = store.config.effectiveRoutingMode(for: prof.routingMode, profileId: prof.id)
        let usesVpn = activeMode.usesVpn && !store.config.activeSubscriptions(for: prof.id).isEmpty
        let hasTorNodes = usesVpn && store.hasCachedTorrentNodes(for: prof.id)
        let opts = ConfigStore.torrentRouteOptions(usesVpn: usesVpn, hasTorrentNodes: hasTorNodes)
        var autoSelect: [MenuOption] = []
        var customPresets: [MenuOption] = []
        var block: [MenuOption] = []
        var direct: [MenuOption] = []
        for raw in opts {
            let opt = MenuOption(
                rawValue: raw,
                displayTitle: model.localizedGroupName(raw),
                flagCode: nil
            )
            if raw == "VPN Торренты Авто" {
                autoSelect.append(opt)
            } else if raw.hasPrefix("VPN ") {
                customPresets.append(opt)
            } else if raw == "REJECT" {
                block.append(opt)
            } else {
                direct.append(opt)
            }
        }
        var res: [MenuSection] = []
        if !autoSelect.isEmpty { res.append(MenuSection(header: model.tr("Автовыбор", "Auto Select"), items: autoSelect)) }
        if !customPresets.isEmpty { res.append(MenuSection(header: model.tr("Настраиваемые пресеты", "Configurable Presets"), items: customPresets)) }
        if !block.isEmpty { res.append(MenuSection(header: model.tr("Блокировка", "Block"), items: block)) }
        if !direct.isEmpty { res.append(MenuSection(header: model.tr("Напрямую", "Direct"), items: direct)) }
        return res
    }

    private func offlineMenuSections(forDirection dirCode: String? = nil) -> [MenuSection] {
        let prof = selectedProfile
        let activeMode = store.config.effectiveRoutingMode(for: prof.routingMode, profileId: prof.id)
        let forbidDir = dirCode.map { prof.isDirectForbidden(for: $0) } ?? false
        let autoDirs = store.availableAutoDirections(for: prof.id)
        let rawOptions = ConfigStore.routeOptions(
            for: activeMode,
            hasHy2: store.config.selfSniEnabled && !store.config.hy2Password.isEmpty && store.config.hasConfiguredVps,
            enabledDirections: prof.normalizedDirections,
            forbidDirect: forbidDir,
            vpsCountryCode: model.vpsCountryCode,
            directionCode: dirCode,
            includeGamesAuto: true,
            availableAutoDirs: autoDirs,
            hasWhitelistNodes: store.hasCachedWhitelistNodes(for: prof.id)
        )
        let autoPoolTags: Set<String> = [
            "VPN Авто", "VPN (БС) Авто", "VPN Игры Авто", "VPN Торренты Авто",
            "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто"
        ]
        var autoSelect: [MenuOption] = []
        var sysPresets: [MenuOption] = []
        var customPresets: [MenuOption] = []
        var direct: [MenuOption] = []
        for raw in rawOptions {
            let norm = ConfigStore.normalizeLegacyRoute(raw)
            let opt = MenuOption(
                rawValue: norm,
                displayTitle: model.localizedGroupName(norm),
                flagCode: model.countryFlagCode(forCategoryOrTarget: norm)
            )
            if autoPoolTags.contains(norm) {
                autoSelect.append(opt)
            } else if norm.hasPrefix("VPS") || norm.contains("→ VPS") {
                sysPresets.append(opt)
            } else if norm.hasPrefix("VPN ") {
                customPresets.append(opt)
            } else {
                direct.append(opt)
            }
        }
        var res: [MenuSection] = []
        if !autoSelect.isEmpty { res.append(MenuSection(header: model.tr("Автовыбор", "Auto Select"), items: autoSelect)) }
        if !sysPresets.isEmpty { res.append(MenuSection(header: model.tr("Системные пресеты", "System Presets"), items: sysPresets)) }
        if !customPresets.isEmpty { res.append(MenuSection(header: model.tr("Настраиваемые пресеты", "Configurable Presets"), items: customPresets)) }
        if !direct.isEmpty { res.append(MenuSection(header: model.tr("Напрямую", "Direct"), items: direct)) }
        if res.count == 1 {
            return [MenuSection(header: nil, items: res[0].items)]
        }
        return res
    }

    private func categoryIcon(_ rawName: String) -> String {
        switch rawName {
        case "🌍 Мир": return "globe"
        case "🇷🇺 РФ", "🇧🇾 РБ", "🇦🇿 АЗ": return "mappin.and.ellipse"
        case "📞 Звонки", "Звонки (БС)": return "phone.connection"
        case "🎮 Игры": return "gamecontroller"
        case "🔔 Push": return "bell"
        case "🧲 Торренты": return "arrow.up.arrow.down.circle"
        case "⭐ Исключения": return "star.circle"
        default: return "arrow.triangle.branch"
        }
    }

    private var allRuleGroups: [ProxyGroupItem] {
        let primaryOrder = orderedAllRuleRawNames
        let knownSet = Set(primaryOrder)
        let primary = primaryOrder.compactMap { raw in
            model.categoryGroups.first { $0.name == raw }
        }
        let extra = model.categoryGroups.filter { !knownSet.contains($0.name) }
        return primary + extra
    }

    private struct SelectedRouteMeta {
        let title: String
        let detail: String?
        let flagCode: String?
        let badges: [PingDisplay]
    }

    private func selectedRouteMeta(for rawSelected: String, isCategory: Bool) -> SelectedRouteMeta {
        let norm = ConfigStore.normalizeLegacyRoute(rawSelected)
        if norm == "DIRECT" {
            return SelectedRouteMeta(title: norm, detail: nil, flagCode: nil, badges: [])
        }
        if norm == "REJECT" {
            return SelectedRouteMeta(
                title: model.tr("Заблокировать (REJECT)", "Block (REJECT)"),
                detail: nil,
                flagCode: nil,
                badges: []
            )
        }
        let multiSubs = model.hasMultipleActiveSubscriptions
        if isCategory {
            let isSysVps = (norm == "VPS" || norm == "VPS (Hysteria2)" || norm.contains("→ VPS"))
            let leaf = (norm.hasPrefix("VPN ") && !isSysVps) ? model.resolveLeafName(for: norm) : nil
            var catBadges: [PingDisplay] = []
            if multiSubs, let lf = leaf, let prov = model.splitProviderSuffix(lf).provider {
                catBadges.append(PingDisplay(text: prov, colorDelay: 0, tone: .neutral))
            }
            return SelectedRouteMeta(
                title: model.localizedGroupName(norm),
                detail: leaf.map { model.cleanLocationName($0) },
                flagCode: leaf.flatMap { model.extractFlagCode(from: $0) } ?? model.countryFlagCode(forCategoryOrTarget: norm),
                badges: catBadges
            )
        }
        var manualBadges: [PingDisplay] = []
        if multiSubs, let prov = model.splitProviderSuffix(norm).provider {
            manualBadges.append(PingDisplay(text: prov, colorDelay: 0, tone: .neutral))
        }
        return SelectedRouteMeta(
            title: model.cleanLocationName(norm),
            detail: nil,
            flagCode: model.extractFlagCode(from: norm),
            badges: manualBadges
        )
    }

    private func saveOfflineDefault(_ update: (inout DefaultRoutesConfig) -> Void) {
        if let idx = store.config.profiles.firstIndex(where: { $0.id == selectedProfile.id }) {
            update(&store.config.profiles[idx].defaults)
            let isActive = store.config.profiles[idx].id == store.config.activeProfile.id
            if isActive {
                store.config.defaults = store.config.profiles[idx].defaults
            }
            store.save()
            if isActive {
                model.autoApplyConfigToCore()
            } else if store.config.hasConfiguredVps {
                vps.pushSubgenStateToVPS(configStore: store, appState: nil)
            }
        } else {
            update(&store.config.defaults)
            store.save()
            model.autoApplyConfigToCore()
        }
    }

    private func presetSubtitle(_ rawName: String) -> String? {
        let norm = ConfigStore.normalizeLegacyRoute(rawName)
        let trLabel = model.vpsPrimaryTransportLabel
        let ccName = model.vpsCountryName
        let ccCode = model.vpsCountryCode
        switch norm {
        case "VPN Ручной":
            return model.tr(
                "Фиксированный сервер подписки вместо автовыбора. Удобно для стриминга, сервисов и сайтов с привязкой к стране.",
                "Fixed subscription server instead of auto-select. Useful for streaming, subscriptions, and region-locked services."
            )
        case "VPN Игры":
            return model.tr(
                "Ручной выбор сервера подписки для игр и голосовых комнат (альтернатива автовыбору «VPN Игры Авто»).",
                "Manually pinned subscription server for gaming and voice rooms (alternative to “VPN Games Auto”)."
            )
        case "VPN Игры Авто":
            return model.tr(
                "Автовыбор быстрого сервера подписки с минимальным пингом для Steam, Roblox, MLBB и голосовых комнат.",
                "Automatically selects the lowest-latency subscription node for Steam, Roblox, MLBB, and voice chat."
            )
        case "VPN Торренты":
            return model.tr(
                "Ручной выбор безопасного Torrent/P2P-узла (защищает от блокировки подписки и VPS).",
                "Manually pinned safe Torrent/P2P node (protects subscriptions and VPS from bans)."
            )
        case "VPN Торренты Авто":
            return model.tr(
                "Автовыбор лучшего безопасного Torrent/P2P-узла подписки; без P2P-узлов правило уходит в REJECT.",
                "Automatically selects the best safe Torrent/P2P node; falls back to REJECT if no P2P nodes exist."
            )
        case "VPN РФ", "VPN РБ", "VPN АЗ":
            let dirCode = norm == "VPN РБ" ? "BY" : (norm == "VPN АЗ" ? "AZ" : "RU")
            let dirName = model.countryDisplayName(for: dirCode)
            return model.tr(
                "Ручной сервер подписки для направления «\(dirName)» вместо автовыбора.",
                "Manually pinned subscription server for \(dirName) websites and regional services."
            )
        case "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто":
            let dirCode = norm == "VPN РБ Авто" ? "BY" : (norm == "VPN АЗ Авто" ? "AZ" : "RU")
            let dirName = model.countryDisplayName(for: dirCode)
            return model.tr(
                "Автовыбор рабочего узла «\(dirName)» с автопереключением для местных банков и госсервисов из-за границы.",
                "Automatically maintains a healthy \(dirName) node for domestic banks and regional services while abroad."
            )
        case "VPN Авто → VPS":
            return model.tr(
                "Основной двойной маршрут для «Мир»: вход через быстрый узел подписки, выход с твоего VPS (\(ccCode)) по \(trLabel) (TCP).",
                "Primary double route for World: enters via a fast subscription node and exits from your \(ccCode) VPS over \(trLabel) (TCP)."
            )
        case "VPN (БС) Авто → VPS":
            return model.tr(
                "Запасная двойная цепочка при жёстких белых списках (БС): вход через обходной БС-узел подписки (XHTTP/WS/ShadowTLS/Mieru), выход с твоего VPS (\(ccCode)) по \(trLabel) (TCP).",
                "Fallback double chain for strict carrier whitelists (БС): enters via a whitelist-bypass node (XHTTP/WS/ShadowTLS/Mieru) and exits from your \(ccCode) VPS over \(trLabel) (TCP)."
            )
        case "VPN Ручной → VPS":
            return model.tr(
                "Двойной туннель через выбранный вручную сервер подписки с выходом с твоего VPS (\(ccCode)) по протоколу \(trLabel) (TCP).",
                "Double tunnel via manually chosen subscription server exiting from your \(ccCode) VPS over \(trLabel) (TCP)."
            )
        case "VPS":
            return model.tr(
                "Прямой канал до твоего VPS (\(ccName)) по \(trLabel) (TCP + TLS 1.3): для локальных банков и обхода DPI в один шаг.",
                "Direct channel to your \(ccName) VPS over \(trLabel) (TCP + TLS 1.3): for local banks and single-hop DPI bypass."
            )
        case "VPS (Hysteria2)":
            return model.tr(
                "Прямой запасной канал на VPS (\(ccCode)) по Hysteria2 (UDP/QUIC): спасает на слабом 4G/LTE, плохом Wi‑Fi или резке TCP.",
                "Direct VPS (\(ccCode)) backup over Hysteria2 (UDP/QUIC): helps on weak 4G/LTE, lossy Wi‑Fi, or when TCP is throttled."
            )
        case "VPN Авто":
            return model.tr(
                "Самый быстрый зарубежный узел подписки с автопереключением при сбое (обычный VPN‑IP без VPS).",
                "Fastest foreign subscription node with auto-failover (standard foreign IP without your VPS)."
            )
        case "VPN (БС) Авто":
            return model.tr(
                "Отдельный авто-пул спец-узлов обхода белых списков (БС: XHTTP, WS, ShadowTLS, Mieru): включается 3-м уровнем при отказе обычных серверов или выбирается вручную.",
                "Dedicated auto pool of whitelist-bypass (БС) nodes (XHTTP, WS, ShadowTLS, Mieru): activates as Tier-3 failover or can be selected directly."
            )
        case "VPN Авто (VPS)":
            return model.tr(
                "Транзитный вход подписки для двойной цепочки: сам выбирает быстрейший рабочий узел до VPS (\(ccCode)).",
                "Dedicated transit hop for the double chain: picks the fastest working node to your VPS (\(ccCode))."
            )
        case "DIRECT":
            return model.tr(
                "Прямое подключение через твоего провайдера без VPN и VPS. Используется для локальной сети и сайтов текущей страны.",
                "Direct connection via your ISP without VPN or VPS. Used for local network devices and trusted domestic sites."
            )
        default:
            return nil
        }
    }

    private func presetInfoPopover(for rawName: String) -> (title: String, message: String) {
        let norm = ConfigStore.normalizeLegacyRoute(rawName)
        let trLabel = model.vpsPrimaryTransportLabel
        let ccName = model.vpsCountryName
        let ccCode = model.vpsCountryCode
        let isVision = (trLabel == "Vision")
        let transportPlain = isVision
            ? model.tr(
                "Что такое Vision: технология бесшовной передачи внутри TLS 1.3 (порт 443/tcp). Обычные VPN упаковывают уже зашифрованный трафик сайта во второй слой шифрования — по этому «двойному конверту» системы фильтрации (DPI) вычисляют VPN. Vision передаёт поток напрямую без двойной обёртки: для провайдера это неотличимо от обычного открытия HTTPS-сайта в браузере.",
                "What Vision is: seamless TLS 1.3 stream splicing (443/tcp). Traditional VPNs wrap HTTPS inside a second encryption layer that DPI systems can fingerprint; Vision passes the inner TLS stream without double encryption so traffic looks identical to normal HTTPS browsing."
            )
            : model.tr(
                "Что такое XHTTP: транспорт поверх HTTP/2 (порт 8443/tcp), который разбивает поток данных на обычные веб-запросы и помогает обходить жёсткую фильтрацию длинных соединений.",
                "What XHTTP is: an HTTP/2 stream transport (8443/tcp) that splits data into normal web requests to pass strict packet inspection."
            )

        switch norm {
        case "VPN Авто → VPS":
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Как устроено под капотом: трафик сначала уходит на быстрый зарубежный сервер подписки (url-test среди до 3 кандидатов #1..#3 каждые 30 с), а уже оттуда передаётся на твой личный VPS (\(ccName)) по протоколу \(trLabel).\n\n\(transportPlain)\n\nЗачем использовать: домашний или мобильный провайдер вообще не видит IP твоего сервера, а сайты, банки и ИИ-сервисы (Claude, Antigravity, ChatGPT) всегда видят твой постоянный личный IP \(ccCode).",
                    "Under the hood: traffic probes up to 3 fast subscription entry nodes (#1..#3 via url-test every 30s) and hops to your personal \(ccName) VPS over \(trLabel).\n\n\(transportPlain)\n\nWhy use it: your ISP never sees your VPS IP, while websites, banks, and AI tools always see your dedicated \(ccCode) IP."
                )
            )
        case "VPN (БС) Авто → VPS":
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Резервная двойная цепочка на случай блокировки обычных VPN-серверов по белым спискам (БС): трафик идёт через маскировочный узел подписки (VLESS + XHTTP + Reality, живой WS + TLS, ShadowTLS или TCP Mieru; мульти-выбор #1..#3 на Mac/Android), а затем на твой VPS (\(ccName)) по \(trLabel).\n\nЗачем использовать: помогает пробиться через жёсткую сотовую сеть и при этом сохранить постоянный чистый IP \(ccCode).",
                    "Fallback double chain when carrier whitelists (БС) block standard VPN nodes: enters via VLESS + XHTTP + Reality, live-probed WebSocket + TLS, ShadowTLS, or TCP Mieru (multi-candidate url-test #1..#3 on Mac/Android) and exits from your personal \(ccName) VPS over \(trLabel).\n\nWhy use it: punches through strict mobile restrictions while preserving your dedicated \(ccCode) IP."
                )
            )
        case "VPN Ручной → VPS":
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Такая же двойная цепочка до твоего VPS (\(ccCode)) по протоколу \(trLabel), но первый транзитный сервер ты фиксируешь сам в строке «VPN Ручной».\n\n\(transportPlain)\n\nЗачем использовать: удобно, если автовыбор переключает входной сервер, а тебе нужен конкретный город (например, Франкфурт или Стамбул) с самым стабильным маршрутом до VPS.",
                    "Same double chain to your \(ccCode) VPS over \(trLabel), except you pin the entry hop manually in “Manual VPN”.\n\n\(transportPlain)\n\nWhy use it: helpful when you want to lock a specific city with the cleanest route to your VPS."
                )
            )
        case "VPS":
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Прямое соединение с твоим личным сервером (\(ccName)) в один шаг без промежуточного VPN. Под капотом настроен 4-ярусный fallback: VPS · Основной (443/tcp) → VPS (Fallback SNI 8444/tcp) → VPN Авто → VPS → VPN (БС) Авто → VPS (на Mac с защитой строгого IP).\n\n\(transportPlain)\n\nЗачем использовать: даёт меньший пинг и более высокую скорость, чем двойная цепочка — отлично подходит для банков \(ccName), звонков и ежедневной работы, а при сбое прямого канала сам подхватит резерв.",
                    "Single-hop direct tunnel to your personal \(ccName) server with automatic 4-tier fallback under the hood (Primary 443/tcp → Fallback SNI 8444/tcp → VPN Auto → VPS → VPN (БС) Auto → VPS, respecting Strict VPS IP Lock on Mac).\n\n\(transportPlain)\n\nWhy use it: lower latency and higher speed than a double chain whenever direct access works, with automatic backup failover if throttled."
                )
            )
        case "VPS (Hysteria2)":
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Что такое Hysteria2: современный протокол поверх UDP / QUIC (порт 443/udp) с собственным алгоритмом контроля перегрузки вместо обычного TCP.\n\nЗачем использовать: в обычном TCP потеря даже одного пакета тормозит всю очередь данных. Hysteria2 держит высокую скорость на слабом 4G/LTE, перегруженном Wi‑Fi в отеле или кафе, а также выручает, когда оператор искусственно режет TCP-соединения. Работает напрямую до твоего VPS (без цепочки).",
                    "What Hysteria2 is: a UDP/QUIC protocol (443/udp) with custom congestion control instead of TCP.\n\nWhy use it: eliminates TCP head-of-line blocking on weak 4G/LTE, congested hotel Wi‑Fi, or networks that throttle TCP. Connects directly to your VPS."
                )
            )
        case "VPN Авто":
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Под капотом: ядро (Mihomo) каждые 25 с держит 3-ярусный type: fallback — «VPN Быстрый Авто» (EU, опрос 30 с Mac / 60 с телефон) → «VPN Резерв Авто» (90 с / 180 с) → «VPN (БС) Авто» (30 с / 45 с).\n\nЗачем использовать: когда не нужен личный IP твоего VPS, а нужен просто быстрый зарубежный VPN‑адрес с надёжным автопереключением.",
                    "Under the hood: Mihomo runs a 25s 3-tier fallback across Fast EU (30s Mac / 60s mobile) → Reserve (90s / 180s) → VPN (БС) Auto (30s / 45s).\n\nWhy use it: when you want a fast general foreign VPN IP with automatic multi-tier failover instead of your personal VPS IP."
                )
            )
        case "VPN (БС) Авто":
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Пул обхода операторских белых списков (БС): VLESS + XHTTP + Reality (x-padding-bytes), живые WebSocket + TLS http/1.1 узлы (проверка 101 от любого провайдера), ShadowTLS v3 и Mieru (в Mihomo строгий type: fallback каждые 30 с Mac / 45 с телефон с приоритетом XHTTP > WS на iOS; в sing-box — urltest каждые 3 мин).\n\nЗачем отдельный: БС-узлы обычно имеют больший пинг, поэтому не участвуют в быстрой гонке «VPN Авто», а служат 3-м резервным уровнем авто-фоллбека или ручным спасением при мобильных ограничениях.",
                    "Carrier whitelist-bypass (БС) pool using VLESS + XHTTP + Reality (x-padding-bytes), live-probed WebSocket + TLS http/1.1 nodes, ShadowTLS v3, and Mieru (strict Mihomo type: fallback every 30s Mac / 45s mobile ranking XHTTP ahead of WS on iOS; sing-box 3m urltest).\n\nWhy separate: higher latency than direct EU nodes, so they stay out of the fast race in “VPN Auto” and serve as Tier-3 auto-fallback or manual bypass."
                )
            )
        case "VPN Авто (VPS)":
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Технический входной узел специально для связки «VPN Авто → VPS» (\(ccCode)).\n\nЗачем нужен отдельно: если один из серверов подписки плохо связывается именно с твоим VPS, система автолечения переключит только этот входной узел на рабочий, не трогая твой обычный «VPN Авто» и не меняя выходной IP \(ccCode).",
                    "Dedicated entry selector used exclusively by “VPN Auto → VPS” (\(ccCode)).\n\nWhy separate: allows auto-heal to rotate a transit hop that can’t reach your VPS without disturbing regular “VPN Auto” or changing your \(ccCode) exit IP."
                )
            )
        case "VPN Ручной":
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Позволяет вручную закрепить конкретную страну или город из твоей подписки VPN (без автоматических переключений). Используется как самостоятельный маршрут и как входное плечо для «VPN Ручной → VPS» (\(ccCode)).",
                    "Pins a specific country or city from your VPN subscription without automatic switching. Used standalone or as the entry hop for “Manual VPN → VPS” (\(ccCode))."
                )
            )
        case "VPN Игры":
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Позволяет вручную закрепить конкретный игровой узел подписки (например, GAMING Hysteria2/VLESS с низким пингом). Автоматический выбор игр вынесен в системный пул «VPN Игры Авто».",
                    "Manually pins a specific gaming subscription server (e.g., low-latency GAMING nodes). Automatic gaming selection lives in “VPN Games Auto”."
                )
            )
        case "VPN Игры Авто":
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Автоматически выбирает и поддерживает быстрый узел подписки с минимальной задержкой для Steam, Roblox, MLBB и голосовых комнат.",
                    "Automatically probes and maintains the lowest-latency subscription node for Steam, Roblox, MLBB, and voice chat."
                )
            )
        case "VPN Торренты":
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Позволяет вручную закрепить конкретный безопасный Torrent/P2P-узел из подписки. Обычные VPN-серверы и твой VPS сюда не допускаются, чтобы не словить перевыпуск ключа или DMCA-абузу.",
                    "Manually pins a specific safe Torrent/P2P node from your subscription. Regular VPN servers and your personal VPS are excluded to prevent key revocation or DMCA complaints."
                )
            )
        case "VPN Торренты Авто":
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Автоматически выбирает самый быстрый безопасный Torrent/P2P-узел из активной подписки для 6-слойной защиты BitTorrent/P2P (протокол, DHT и трекеры, порты 6881–6999/8621/51413, процессы на Mac и package_name на Android/ТВ). Если в подписке нет P2P-узлов — пресет скрывается и трафик автоматически уходит в REJECT.",
                    "Automatically picks the fastest safe Torrent/P2P node in your subscription for 6-layer BitTorrent/P2P protection (protocol, DHT & trackers, ports 6881–6999/8621/51413, Mac processes, and Android/TV package_name). When 0 P2P nodes exist, traffic fails closed to REJECT."
                )
            )
        case "VPN РФ", "VPN РБ", "VPN АЗ":
            let dirCode = norm == "VPN РБ" ? "BY" : (norm == "VPN АЗ" ? "AZ" : "RU")
            let dirName = model.countryDisplayName(for: dirCode)
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Позволяет вручную выбрать сервер подписки для сайтов и банков направления «\(dirName)» вместо автоматического пула.",
                    "Manually pins a subscription server for domestic banks and websites of \(dirName)."
                )
            )
        case "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто":
            let dirCode = norm == "VPN РБ Авто" ? "BY" : (norm == "VPN АЗ Авто" ? "AZ" : "RU")
            let dirName = model.countryDisplayName(for: dirCode)
            return (
                model.localizedGroupName(norm),
                model.tr(
                    "Автоматически подбирает рабочий сервер страны «\(dirName)» для местных банков и госсервисов, когда ты находишься за её пределами.",
                    "Automatically selects a working \(dirName) node for domestic banks and services while abroad."
                )
            )
        default:
            return (
                "DIRECT",
                model.tr(
                    "Прямой выход в интернет мимо VPN и VPS напрямую через твоего текущего провайдера.\n\nЗачем использовать: даёт минимальный физический пинг для местных сайтов и банков страны, где ты сейчас находишься, для онлайн-игр без блокировок и для системных уведомлений Push.",
                    "Bypasses all VPNs and proxies, connecting directly through your local ISP.\n\nWhy use it: lowest physical latency for local domestic websites, unblocked games, and Apple/Google push notifications."
                )
            )
        }
    }

    private func presetErrorPopover(for rawName: String) -> (title: String, message: String) {
        let norm = ConfigStore.normalizeLegacyRoute(rawName)
        if norm == "VPS" || norm == "VPS (Hysteria2)" {
            return (
                model.tr("VPS не отвечает", "VPS Unreachable"),
                model.tr(
                    "Прямой замер до твоего VPS (\(model.vpsCountryCode)) завершился с ошибкой или таймаутом. Проверь службы во вкладке «VPS» или повтори замер пинга.",
                    "Direct latency probe to your VPS (\(model.vpsCountryCode)) failed or timed out. Check services in the VPS tab or re-measure pings."
                )
            )
        }
        if norm.contains("→") {
            return (
                model.tr("Транзитный узел не доходит до VPS", "Transit Node Cannot Reach VPS"),
                model.tr(
                    "Прямой пинг до выбранного узла подписки есть, но сам этот сервер сбрасывает или не пропускает транзитные подключения к твоему VPS по 443/tcp или 8444/tcp (таймаут на 2-м шаге цепочки). Это ограничение со стороны узла провайдера — выбери другую локацию в «VPN Ручной».",
                    "The chosen subscription node itself responds, but drops or blocks transit connections to your VPS on 443/tcp or 8444/tcp (hop 2 timed out). This is a restriction on that commercial node — pick a different location in Manual VPN."
                )
            )
        }
        return (
            model.tr("Сервер не отвечает", "Server Unreachable"),
            model.hasDetectedRouteIssue
                ? model.tr(
                    "Выбранный узел не ответил на замер задержки. Выбери другой сервер из списка или нажми «Починить маршруты».",
                    "The selected node timed out during latency check. Pick another server or click Fix Routes."
                )
                : model.tr(
                    "Выбранный узел не ответил на замер задержки. Попробуй выбрать другой сервер из списка или повторить замер.",
                    "The selected node timed out during latency check. Try picking another server or re-measuring pings."
                )
        )
    }

    private func fallbackTooltipText(for origin: String?) -> String? {
        guard let origin else { return nil }
        let name = model.localizedGroupName(origin)
        return model.tr(
            "Резерв вместо «\(name)»\nВернётся сам при восстановлении",
            "Fallback for «\(name)»\nAuto-recovers when restored"
        )
    }

    var body: some View {
        let prof = selectedProfile
        let viewingInactiveProfile = prof.id != store.config.activeProfile.id

        Form {
            if !model.apiConnected || viewingInactiveProfile {
                offlineOrInactiveSections(prof: prof)
            } else {
                liveBannerSection
                liveRulesSection
                liveEditablePresetsSection(prof: prof)
                liveAutoSelectSection(prof: prof)
                liveSystemPresetsSection(prof: prof)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func offlineOrInactiveSections(prof: RoutingProfile) -> some View {
        let activeMode = store.config.effectiveRoutingMode(for: prof.routingMode, profileId: prof.id)
        if !model.apiConnected {
            Section {
                CenteredEmptyState(
                    systemImage: model.wdFrozen ? "lock.shield.fill" : "wifi.slash",
                    title: model.wdFrozen
                        ? model.tr("Интернет заблокирован Kill Switch", "Internet Blocked by Kill Switch")
                        : model.tr("VPN выключен", "VPN Disconnected"),
                    subtitle: model.wdFrozen
                        ? model.tr("Внешний трафик полностью заблокирован в режиме Strict Lockdown. Включи VPN или отключи Kill Switch для прямого доступа.", "External traffic is blocked in Strict Lockdown mode. Enable VPN or turn off Kill Switch for DIRECT access.")
                        : model.tr("Подключи VPN, чтобы переключать живые маршруты и видеть задержки.", "Connect VPN to switch live routes and view latencies.")
                ) {
                    HStack(spacing: 10) {
                        Button(action: { model.toggleClash(enable: true) }) {
                            Text(model.tr("Подключить VPN", "Connect VPN"))
                                .padding(.horizontal, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)

                        if model.wdFrozen {
                            Button(model.tr("Выйти в Direct (вкл. сеть)", "Unlock Direct Network")) {
                                model.toggleWatchdog(enable: false)
                            }
                            .controlSize(.large)
                        }
                    }
                }
            }
        } else {
            Section {
                CardRow {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "person.crop.circle.badge.clock")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22)
                        StatusRowLabel(
                            title: model.tr("Просмотр маршрутов профиля «\(prof.name)»", "Editing Routes for «\(prof.name)»"),
                            subtitle: model.tr("Сейчас на Mac активен другой профиль («\(store.config.activeProfile.name)»). Изменения сохраняются в этот профиль; нажми «Активировать», чтобы переключить Mac.", "Another profile («\(store.config.activeProfile.name)») is currently active on this Mac. Changes save to this profile.")
                        )
                    }
                } trailing: {
                    Button(model.tr("Активировать", "Activate")) {
                        model.switchActiveProfile(prof.id)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }

        Section {
            let profAutoDirs = store.availableAutoDirections(for: prof.id)
            let wSel = store.config.clampedRoute(prof.defaults.world, for: activeMode, profileId: prof.id, availableAutoDirs: profAutoDirs)
            RoutePickerRow(
                model: model,
                icon: "globe",
                title: model.localizedGroupName("🌍 Мир"),
                selected: wSel,
                sections: offlineMenuSections(),
                disabled: false
            ) { picked in saveOfflineDefault { $0.world = picked } }

            ForEach(prof.normalizedDirections, id: \.self) { dc in
                if let catTag = ConfigStore.categoryTag(forDirection: dc) {
                    let curVal = prof.defaults.route(for: catTag)
                    let clamped = store.config.clampedRoute(curVal, for: activeMode, directionCode: dc, forbidDirect: prof.isDirectForbidden(for: dc), profileId: prof.id, availableAutoDirs: profAutoDirs)
                    RoutePickerRow(
                        model: model,
                        icon: "mappin.and.ellipse",
                        leadingFlagCode: dc,
                        title: model.localizedGroupName(catTag),
                        selected: clamped,
                        sections: offlineMenuSections(forDirection: dc),
                        disabled: false
                    ) { picked in
                        saveOfflineDefault { $0.setRoute(picked, for: catTag) }
                    }
                }
            }

            let worldSections = offlineMenuSections()
            let gSel = store.config.clampedRoute(prof.defaults.games, for: activeMode, profileId: prof.id, availableAutoDirs: profAutoDirs)
            RoutePickerRow(
                model: model,
                icon: "gamecontroller",
                title: model.localizedGroupName("🎮 Игры"),
                selected: gSel,
                sections: worldSections,
                disabled: false
            ) { picked in saveOfflineDefault { $0.games = picked } }

            let pSel = store.config.clampedRoute(prof.defaults.push, for: activeMode, profileId: prof.id, availableAutoDirs: profAutoDirs)
            RoutePickerRow(
                model: model,
                icon: "bell",
                title: model.localizedGroupName("🔔 Push"),
                selected: pSel,
                sections: worldSections,
                disabled: false
            ) { picked in saveOfflineDefault { $0.push = picked } }

            let tUsesVpn = activeMode.usesVpn && !store.config.activeSubscriptions(for: prof.id).isEmpty
            let tHasNodes = tUsesVpn && store.hasCachedTorrentNodes(for: prof.id)
            let tHasProxy = tUsesVpn || (activeMode.usesVps && store.config.hasConfiguredVps)
            let tSel = ConfigStore.clampedTorrentRoute(prof.defaults.torrents, usesVpn: tUsesVpn, hasTorrentNodes: tHasNodes, hasAnyProxy: tHasProxy)
            RoutePickerRow(
                model: model,
                icon: "arrow.up.arrow.down.circle",
                title: model.localizedGroupName("🧲 Торренты"),
                selected: tSel,
                sections: offlineTorrentMenuSections(for: prof),
                disabled: false
            ) { picked in saveOfflineDefault { $0.torrents = picked } }

            let eSel = store.config.clampedRoute(prof.defaults.exceptions, for: activeMode, profileId: prof.id, availableAutoDirs: profAutoDirs)
            RoutePickerRow(
                model: model,
                icon: "star.circle",
                title: model.localizedGroupName("⭐ Исключения"),
                selected: eSel,
                sections: worldSections,
                disabled: false
            ) { picked in saveOfflineDefault { $0.exceptions = picked } }
        } header: {
            SectionHeaderText(model.tr("Правила · по умолчанию", "Rules · Defaults"))
        }
    }

    @ViewBuilder
    private var liveBannerSection: some View {
        switch model.routeBannerState {
        case .hidden:
            EmptyView()
        case .issues(let bannerIssues):
            Section {
                ForEach(bannerIssues) { issue in
                    CardRow {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: issue.icon)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(issue.severity == "err" ? StatusPalette.red : StatusPalette.amber)
                                    .frame(width: 22)
                                StatusRowLabel(
                                    title: issue.title,
                                    subtitle: issue.subtitle
                                )
                            }

                            if !issue.actions.isEmpty {
                                Divider().opacity(0.45)
                                HStack(spacing: 8) {
                                    ForEach(issue.actions) { act in
                                        Button(act.label) {
                                            if act.id == "open_vps" {
                                                holder.section = .vps
                                            } else if act.id == "open_profile_params" {
                                                holder.section = .profileParams
                                            } else if act.id == "open_subscriptions" {
                                                holder.section = .subscriptions
                                            } else if act.id == "open_settings" {
                                                holder.section = .settings
                                            } else {
                                                model.runRouteBannerAction(act.id)
                                            }
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .help(act.label)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Активное состояние · блок скроется после устранения причины", "Active Issue · Clears Automatically When Resolved"))
            }
            .id("routes-live-banner-section")
            .transition(.opacity)
        case .resolved(let resolvedMsg):
            Section {
                CardRow {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(StatusPalette.green)
                            .frame(width: 22)
                        Text(resolvedMsg)
                            .font(.body)
                            .foregroundStyle(.primary)
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Состояние маршрутов · закроется автоматически", "Route Status · Closing Automatically"))
            }
            .id("routes-live-banner-section")
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var liveRulesSection: some View {
        let isMeasuring = model.isBusy("ping") || model.isBusy("heal")
        let items = allRuleGroups
        if !items.isEmpty {
            Section {
                ForEach(items) { grp in
                    let origin = model.preFallbackOrigin[grp.name] ?? model.fallbackInfo[grp.name]
                    let meta = selectedRouteMeta(for: grp.now, isCategory: true)
                    RoutePickerRow(
                        model: model,
                        icon: categoryIcon(grp.name),
                        leadingFlagCode: model.countryFlagCode(forCategoryOrTarget: grp.name),
                        title: model.localizedGroupName(grp.name),
                        fallbackTooltip: fallbackTooltipText(for: origin),
                        selected: grp.now,
                        selectedTitle: meta.title,
                        selectedDetail: meta.detail,
                        selectedFlagCode: meta.flagCode,
                        selectedBadges: meta.badges,
                        pingDisplay: model.resolvedPingDisplay(for: grp.now),
                        isMeasuring: isMeasuring,
                        sections: model.menuSections(for: grp, isCategory: true),
                        disabled: model.isBusy("heal") || model.azHealing
                    ) { opt in
                        model.selectProxy(group: grp.name, target: opt)
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Правила", "Rules"))
            }
        }
    }

    @ViewBuilder
    private func liveEditablePresetsSection(prof: RoutingProfile) -> some View {
        let isMeasuring = model.isBusy("ping") || model.isBusy("heal")
        let activeMode = store.config.effectiveRoutingMode(for: prof.routingMode, profileId: prof.id)
        let vpsDialerRaw = model.vpsDialerGroupName()
        let editablePresets = activeMode.usesVpn
            ? model.serverGroups.filter { $0.name != vpsDialerRaw && $0.name != "VPN Авто (AZ)" && $0.name != "VPN Авто (VPS)" }
            : []
        if !editablePresets.isEmpty {
            Section {
                ForEach(editablePresets) { grp in
                    let origin = model.preFallbackOrigin[grp.name] ?? model.fallbackInfo[grp.name]
                    let meta = selectedRouteMeta(for: grp.now, isCategory: false)
                    let err = presetErrorPopover(for: grp.name)
                    RoutePickerRow(
                        model: model,
                        icon: "network",
                        leadingFlagCode: model.countryFlagCode(forCategoryOrTarget: grp.name),
                        title: model.localizedGroupName(grp.name),
                        subtitle: presetSubtitle(grp.name),
                        infoPopover: presetInfoPopover(for: grp.name),
                        fallbackTooltip: fallbackTooltipText(for: origin),
                        warnFailedChainNodes: (grp.name == "VPN Ручной" && store.config.effectiveRoutingMode(for: prof.routingMode, profileId: prof.id) == .dual),
                        selected: grp.now,
                        selectedTitle: meta.title,
                        selectedDetail: meta.detail,
                        selectedFlagCode: meta.flagCode,
                        selectedBadges: meta.badges,
                        pingDisplay: model.resolvedPingDisplay(for: grp.now),
                        isMeasuring: isMeasuring,
                        errorTitle: err.title,
                        errorMessage: err.message,
                        sections: model.menuSections(for: grp, isCategory: false),
                        disabled: model.isBusy("heal") || model.azHealing
                    ) { opt in
                        model.selectProxy(group: grp.name, target: opt)
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Настраиваемые пресеты", "Configurable Presets"))
            }
        }
    }

    @ViewBuilder
    private func liveAutoSelectSection(prof: RoutingProfile) -> some View {
        let isMeasuring = model.isBusy("ping") || model.isBusy("heal")
        let activeMode = store.config.effectiveRoutingMode(for: prof.routingMode, profileId: prof.id)
        let vpsDialerRaw = model.vpsDialerGroupName()
        let autoNode = model.resolveLeafName(for: "VPN Авто")
        let vpsAutoGrp = (activeMode.usesVpn && activeMode.usesVps)
            ? model.serverGroups.first { $0.name == vpsDialerRaw || $0.name == "VPN Авто (VPS)" || $0.name == "VPN Авто (AZ)" }
            : nil
        let optionalAutoTags: [String] = {
            var list: [String] = ["VPN (БС) Авто", "VPN Игры Авто", "VPN Торренты Авто"]
            for dc in prof.normalizedDirections {
                if let tag = ConfigStore.vpnAutoPoolTag(forDirection: dc) {
                    list.append(tag)
                }
            }
            return list.filter { model.groupResolvedNow[$0] != nil }
        }()
        let hasAnyAuto = activeMode.usesVpn && (autoNode != nil || vpsAutoGrp != nil || !optionalAutoTags.isEmpty)
        if hasAnyAuto {
            Section {
                if let node = autoNode {
                    let err = presetErrorPopover(for: "VPN Авто")
                    let autoBadges: [PingDisplay] = {
                        if model.hasMultipleActiveSubscriptions, let prov = model.splitProviderSuffix(node).provider {
                            return [PingDisplay(text: prov, colorDelay: 0, tone: .neutral)]
                        }
                        return []
                    }()
                    AutoNodeRouteRow(
                        model: model,
                        icon: "network",
                        title: model.localizedGroupName("VPN Авто"),
                        subtitle: presetSubtitle("VPN Авто"),
                        infoPopover: presetInfoPopover(for: "VPN Авто"),
                        resolvedLeaf: model.cleanLocationName(node),
                        flagCode: model.extractFlagCode(from: node),
                        badges: autoBadges,
                        pingDisplay: model.resolvedPingDisplay(for: "VPN Авто"),
                        isMeasuring: isMeasuring,
                        errorTitle: err.title,
                        errorMessage: err.message
                    )
                }
                if let grp = vpsAutoGrp {
                    let origin = model.preFallbackOrigin[grp.name] ?? model.fallbackInfo[grp.name]
                    let leaf = model.resolveLeafName(for: grp.name) ?? grp.now
                    let err = presetErrorPopover(for: grp.name)
                    let vpsAutoBadges: [PingDisplay] = {
                        if model.hasMultipleActiveSubscriptions, let prov = model.splitProviderSuffix(leaf).provider {
                            return [PingDisplay(text: prov, colorDelay: 0, tone: .neutral)]
                        }
                        return []
                    }()
                    AutoNodeRouteRow(
                        model: model,
                        icon: "network",
                        title: model.localizedGroupName(grp.name),
                        subtitle: presetSubtitle(grp.name),
                        infoPopover: presetInfoPopover(for: grp.name),
                        fallbackTooltip: fallbackTooltipText(for: origin),
                        resolvedLeaf: model.cleanLocationName(leaf),
                        flagCode: model.extractFlagCode(from: leaf),
                        badges: vpsAutoBadges,
                        pingDisplay: model.resolvedPingDisplay(for: grp.name),
                        isMeasuring: isMeasuring,
                        errorTitle: err.title,
                        errorMessage: err.message
                    )
                }
                ForEach(optionalAutoTags, id: \.self) { autoTag in
                    if let leaf = model.resolveLeafName(for: autoTag) ?? model.groupResolvedNow[autoTag] {
                        let err = presetErrorPopover(for: autoTag)
                        let poolBadges: [PingDisplay] = {
                            if model.hasMultipleActiveSubscriptions, let prov = model.splitProviderSuffix(leaf).provider {
                                return [PingDisplay(text: prov, colorDelay: 0, tone: .neutral)]
                            }
                            return []
                        }()
                        AutoNodeRouteRow(
                            model: model,
                            icon: "network",
                            leadingFlagCode: model.countryFlagCode(forCategoryOrTarget: autoTag),
                            title: model.localizedGroupName(autoTag),
                            subtitle: presetSubtitle(autoTag),
                            infoPopover: presetInfoPopover(for: autoTag),
                            resolvedLeaf: model.cleanLocationName(leaf),
                            flagCode: model.extractFlagCode(from: leaf),
                            badges: poolBadges,
                            pingDisplay: model.resolvedPingDisplay(for: autoTag),
                            isMeasuring: isMeasuring,
                            errorTitle: err.title,
                            errorMessage: err.message
                        )
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Автовыбор", "Auto Select"))
            }
        }
    }

    @ViewBuilder
    private func liveSystemPresetsSection(prof: RoutingProfile) -> some View {
        let isMeasuring = model.isBusy("ping") || model.isBusy("heal")
        let activeMode = store.config.effectiveRoutingMode(for: prof.routingMode, profileId: prof.id)
        Section {
            if activeMode.usesVps {
                ForEach(model.vpsTargets, id: \.self) { target in
                    let isChain = target.contains("→")
                    let chainFirstGroup = model.chainEntryTarget(for: target)
                    let chainLeaf = isChain ? model.chainEntryLeafName(for: target) : nil
                    let detailText: String = {
                        if isChain {
                            if let leaf = chainLeaf {
                                return model.cleanLocationName(leaf)
                            }
                            return model.localizedGroupName(chainFirstGroup)
                        }
                        return model.vpsCountryName
                    }()
                    let flagCode: String? = isChain
                        ? chainLeaf.flatMap { model.extractFlagCode(from: $0) }
                        : model.vpsCountryCode
                    let err = presetErrorPopover(for: target)

                    let chainBadges: [PingDisplay] = {
                        if isChain, model.hasMultipleActiveSubscriptions, let lf = chainLeaf, let prov = model.splitProviderSuffix(lf).provider {
                            return [PingDisplay(text: prov, colorDelay: 0, tone: .neutral)]
                        }
                        return []
                    }()

                    AutoNodeRouteRow(
                        model: model,
                        icon: isChain ? "link" : "server.rack",
                        title: model.localizedGroupName(target),
                        subtitle: presetSubtitle(target),
                        infoPopover: presetInfoPopover(for: target),
                        resolvedLeaf: detailText,
                        flagCode: flagCode,
                        badges: chainBadges,
                        exitLeaf: isChain ? model.vpsCountryName : nil,
                        exitFlagCode: isChain ? model.vpsCountryCode : nil,
                        pingDisplay: model.resolvedPingDisplay(for: target),
                        isMeasuring: isMeasuring,
                        secondaryDetailStyle: true,
                        errorTitle: err.title,
                        errorMessage: err.message
                    )
                }
            }

            AutoNodeRouteRow(
                model: model,
                icon: "arrow.forward",
                title: "DIRECT",
                subtitle: presetSubtitle("DIRECT"),
                infoPopover: presetInfoPopover(for: "DIRECT"),
                resolvedLeaf: "",
                badges: [PingDisplay(text: model.tr("Без VPN", "No VPN"), colorDelay: 0, tone: .neutral)],
                pingDisplay: model.resolvedPingDisplay(for: "DIRECT"),
                isDirect: true,
                isMeasuring: isMeasuring,
                secondaryDetailStyle: true
            )
        } header: {
            SectionHeaderText(model.tr("Системные пресеты", "System Presets"))
        }
    }
}

// MARK: - 3. Unified Tabbed Rules (Peel Tweaks Style + Apple Passwords Add Sheet)
private struct PushServiceRuleItem: Identifiable {
    let id = UUID()
    let domain: String
    let service: String
    let targetLabel: String
}

private struct SystemRuleInfoItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let badge: String
    var infoMessage: String? = nil
}

struct RulesUnifiedView: View {
    @ObservedObject var model: AppState
    @ObservedObject var store: ConfigStore
    @ObservedObject var holder: MainNavHolder

    private var selectedProfile: RoutingProfile {
        store.config.selectedProfile
    }

    private var effectiveMode: RoutingMode {
        store.config.effectiveRoutingMode(for: selectedProfile.routingMode, profileId: selectedProfile.id)
    }

    private var availRuleTabs: [RulesTab] {
        let hasCountries = !selectedProfile.normalizedDirections.isEmpty
        return RulesTab.allCases.filter { $0 != .countries || hasCountries }
    }

    private var pushDomainItems: [PushServiceRuleItem] {
        let pushRoute = model.localizedGroupName(selectedProfile.defaults.push)
        let hasRu = selectedProfile.normalizedDirections.contains("RU")
        let ruPushRoute = hasRu ? model.localizedGroupName("🇷🇺 РФ") : pushRoute
        return [
            PushServiceRuleItem(
                domain: "push.apple.com, courier.push.apple.com",
                service: model.tr("Apple APNs · 17.57.144.0/22 · TCP 5223, 2195–2197", "Apple APNs · 17.57.144.0/22 · TCP 5223, 2195–2197"),
                targetLabel: pushRoute
            ),
            PushServiceRuleItem(
                domain: "mtalk.google.com, alt1–alt8, fcm.googleapis.com",
                service: model.tr("Google FCM & Firebase · Android / Web · TCP 5228–5230", "Google FCM & Firebase · Android / Web · TCP 5228–5230"),
                targetLabel: pushRoute
            ),
            PushServiceRuleItem(
                domain: "xmpush.xiaomi.com, chat.global.xiaomi.net, mi-msg.com",
                service: model.tr("Xiaomi MiPush / HyperOS (TCP 5222 до WhatsApp)", "Xiaomi MiPush / HyperOS (TCP 5222 before WhatsApp)"),
                targetLabel: pushRoute
            ),
            PushServiceRuleItem(
                domain: "push.hicloud.com, push.samsungosp.com, spp.samsung.com",
                service: model.tr("Huawei HMS & Samsung SPP Push", "Huawei HMS & Samsung SPP Push"),
                targetLabel: pushRoute
            ),
            PushServiceRuleItem(
                domain: "push.services.mozilla.com, wns.windows.com, notify.windows.com",
                service: model.tr("WebPush (Mozilla) & Windows WNS", "WebPush (Mozilla) & Windows WNS"),
                targetLabel: pushRoute
            ),
            PushServiceRuleItem(
                domain: "push.vk.com, pns.vk.com, push.rustore.ru",
                service: model.tr("Российские Push-сервисы (VK / RuStore)", "Russian Push Services (VK / RuStore)"),
                targetLabel: ruPushRoute
            ),
        ]
    }

    private var voipSystemRuleItems: [SystemRuleInfoItem] {
        let callsTargetLabel: String = {
            if effectiveMode == .dual {
                let isSb = store.config.coreEngine == .singBox
                return isSb
                    ? model.tr("Звонки Авто · Звонки (БС) (1-хоп)", "Calls Auto · Calls (WL) (1-hop)")
                    : model.tr("Звонки Авто (1-хоп)", "Calls Auto (1-hop)")
            } else if effectiveMode == .vpnOnly {
                return model.localizedGroupName("VPN Авто")
            } else {
                let hasHy2 = store.config.selfSniEnabled && !store.config.hy2Password.isEmpty
                return hasHy2 ? model.tr("VPS → Hysteria2", "VPS → Hysteria2") : "VPS"
            }
        }()
        let hasRu = selectedProfile.normalizedDirections.contains("RU")
        let ruCallsLabel = hasRu ? model.localizedGroupName("🇷🇺 РФ") : callsTargetLabel
        return [
            SystemRuleInfoItem(
                id: "voip_world",
                title: model.tr("Международные звонки и мессенджеры", "International Calls & Messengers"),
                subtitle: model.tr(
                    "Telegram (+ 14 подсетей MTProto без сниффинга), WhatsApp (TCP 5222 и WHATSAPP_VOIP_CIDRS без Meta 443 HTTPS), FaceTime (вкл. 16393–16402), Slack Huddles (AWS Chime 99.77.128.0/18 и UDP 22466), Google Meet, Microsoft Teams, Zoom (вкл. TCP 8801–8802), Webex, Figma Audio и Miro (доски оставляются на VPS; звонки и WebRTC — через LiveKit 7881/7882, Agora, Twilio, Daily, 100ms, OpenTok, Whereby + 49152–65535/udp и процессы Mac/Android выше QUIC REJECT).",
                    "Telegram (+ 14 MTProto CIDRs without sniffing), WhatsApp (TCP 5222 & non-443 WHATSAPP_VOIP_CIDRS), FaceTime (incl. 16393–16402), Slack Huddles (AWS Chime 99.77.128.0/18 & UDP 22466), Google Meet, Microsoft Teams, Zoom (incl. TCP 8801–8802), Webex, Figma Audio & Miro (boards stay on VPS; calls & WebRTC use LiveKit 7881/7882, Agora, Twilio, Daily, 100ms, OpenTok, Whereby + 49152–65535/udp and Mac/Android processes above QUIC REJECT)."
                ),
                badge: callsTargetLabel,
                infoMessage: model.tr(
                    "Голосовые и видеозвонки в Mihomo идут через скрытый 1-хоповый пул «Звонки Авто» (VPN Быстрый Авто → VPS · Основной → VPS (Fallback SNI) → VPN Авто, lazy: false, 25 с, packet-encoding: xudp), минуя 2-хоповые цепочки и Hysteria2 UDP. В sing-box при наличии БС-узлов доступен 1-тап селектор «Звонки (БС)» [Звонки Авто / VPN Авто ↔ VPN (БС) Авто]. В Telegram выставь «Конфиденциальность → Звонки → Peer-to-Peer → Никто» и убедись, что встроенный «Прокси» выключен (на мобильном, если внизу «Данные и память» есть «Меньше трафика для звонков», выбери «Никогда»). Выделенные демоны звонков на Mac (CallsMediaHelper, avconferenced) закреплены по TCP+UDP, десктоп/Android-процессы мессенджеров и рабочих звонков (Slack, Figma, Miro, Teams, Webex, Discord, Zoom) — по UDP-only (веб-интерфейс и доски остаются на IP VPS в «Мире»), geoip-ru/by/az ограничены строго TCP, эфемерный WebRTC UDP 49152–65535 идёт в «Звонки Авто» (защищая EIM-NAT сокеты от угона), а остаточный не-443 UDP 1–49151 перед MATCH — в «🎮 Игры». IPv6 DC отклоняются до sniff за 1 мс.",
                    "Voice and video calls in Mihomo use the hidden 1-hop pool Calls Auto (VPN Fast Auto → VPS · Primary → VPS (Fallback SNI) → VPN Auto, lazy: false, 25s, packet-encoding: xudp), bypassing 2-hop chains and Hysteria2 UDP. On sing-box, when whitelist-bypass nodes exist, a 1-tap selector “Calls (WL)” [Calls Auto / VPN Auto ↔ VPN (БС) Auto] is also emitted. In Telegram, set “Privacy & Security → Calls → Peer-to-Peer → Nobody” and keep built-in Proxy OFF (on mobile, if “Use Less Data for Calls” appears under Data & Storage, set it to “Never”). Dedicated macOS call helpers (CallsMediaHelper, avconferenced) match TCP+UDP, desktop/Android collaboration & messenger apps (Slack, Figma, Miro, Teams, Webex, Discord, Zoom) match UDP-only (preserving VPS IP for boards/workspaces in World), geoip-ru/by/az are TCP-only, ephemeral WebRTC UDP 49152–65535 goes to Calls Auto (preventing EIM-NAT socket hijack), and remaining non-443 UDP 1–49151 before MATCH routes to Games. IPv6 DCs reject in 1ms before sniff."
                )
            ),
            SystemRuleInfoItem(
                id: "voip_ru",
                title: model.tr("Российские звонки и видеоконференции", "Russian Calls & Video Conferencing"),
                subtitle: model.tr(
                    "Яндекс Телемост, SaluteJazz, VK Звонки, Контур.Толк, МТС Линк, TrueConf, Max + STUN/DTLS с geoip-ru.",
                    "Yandex Telemost, SaluteJazz, VK Calls, Kontur.Talk, MTS Link, TrueConf, Max + STUN/DTLS matching geoip-ru."
                ),
                badge: ruCallsLabel
            ),
        ]
    }

    private var protectionSystemRuleItems: [SystemRuleInfoItem] {
        let worldRoute = store.config.clampedRoute(selectedProfile.defaults.world, for: effectiveMode, profileId: selectedProfile.id)
        let worldIsDirectVps = effectiveMode.usesVps && (worldRoute == "VPS" || worldRoute == "VPS (Hysteria2)" || worldRoute == "VPS · Основной")
        let geminiActive = effectiveMode.usesVps && worldRoute.contains("VPS")
        let fbSni = store.config.effectiveFallbackSni
        var items: [SystemRuleInfoItem] = [
            SystemRuleInfoItem(
                id: "ipv6_trap",
                title: model.tr("Защита от петли TUN и блок IPv6", "TUN Loopback Guard & IPv6 Reject"),
                subtitle: model.tr(
                    "TUN fdfe:dcba:9876::1/126 + ip_version: 6 и 172.19.0.0/30 → REJECT стоят выше ip_is_private и sniff (ниже 53/hijack-dns), исключая петлю TUN, обход и зависание Happy Eyeballs.",
                    "TUN fdfe:dcba:9876::1/126 + ip_version: 6 and 172.19.0.0/30 → REJECT sit above ip_is_private and sniff (below port 53 hijack-dns), preventing TUN loopbacks, leaks, and Happy Eyeballs stalls."
                ),
                badge: "REJECT"
            ),
            SystemRuleInfoItem(
                id: "quic_reject",
                title: model.tr("Блокировка браузерного HTTP/3 QUIC", "Browser HTTP/3 QUIC Block"),
                subtitle: model.tr(
                    "UDP/443 с протоколом QUIC отклоняется (ниже правил Push, VoIP и Игр), переводя браузеры на стабильный TCP TLS 1.3.",
                    "UDP/443 QUIC is rejected below Push, VoIP, and Game rules, steering browsers to reliable TCP TLS 1.3."
                ),
                badge: "REJECT"
            ),
            SystemRuleInfoItem(
                id: "gemini_live",
                title: model.tr("Исключения HTTP/3 QUIC · Gemini Live и Meta", "HTTP/3 QUIC Exceptions · Gemini Live & Meta"),
                subtitle: worldIsDirectVps
                    ? model.tr(
                        "На прямом 1-хоповом VPS («Мир») выше QUIC REJECT пропускаются GEMINI_LIVE_DOMAINS, META_CONTROL_QUIC_DOMAINS (UDP/443 для диплинков и API), а также Google Фото, Instagram CDN, Google Карты и Диск (видеопотоки googlevideo остаются на TCP).",
                        "On direct 1-hop VPS (World), GEMINI_LIVE_DOMAINS, UDP/443 META_CONTROL_QUIC_DOMAINS (deep-links/API), plus Google Photos, Instagram CDN, Google Maps & Drive stay on HTTP/3 above QUIC REJECT (googlevideo streams remain on TCP)."
                    )
                    : model.tr(
                        "На 2-хоповой цепочке «VPN Авто → VPS» выше QUIC REJECT пропускаются GEMINI_LIVE_DOMAINS (gemini.google.com, aistudio.google.com) и точечный UDP/443 для META_CONTROL_QUIC_DOMAINS (диплинки/API facebook.com, fb.watch, instagram.com, instagr.am, ig.me, m.me, threads.net, meta.com без тяжёлых CDN fbcdn.net/cdninstagram.com); полный медиа-QUIC (Google Фото, Instagram CDN, Карты) включается на прямом 1-хоповом VPS.",
                        "On 2-hop “VPN Auto → VPS”, GEMINI_LIVE_DOMAINS and UDP/443-scoped META_CONTROL_QUIC_DOMAINS (deep-link/API endpoints for facebook.com, fb.watch, instagram.com, instagr.am, ig.me, m.me, threads.net, meta.com without bulk fbcdn.net/cdninstagram.com) bypass QUIC REJECT; full media HTTP/3 (Google Photos, Instagram CDN, Maps) enables on direct 1-hop VPS."
                    ),
                badge: geminiActive
                    ? (worldIsDirectVps
                        ? model.tr("1-хоп · VPS + Медиа", "1-hop · VPS + Media")
                        : model.tr("2-хоп · Gemini + Meta", "2-hop · Gemini + Meta"))
                    : (effectiveMode == .vpnOnly
                        ? model.tr("Выкл (в VPN Only)", "Off (VPN Only)")
                        : model.tr("Выкл (Мир не на VPS)", "Off (World != VPS)"))
            ),
            SystemRuleInfoItem(
                id: "doh_fallback",
                title: model.tr("3-ярусный DoH и Real-IP без Fake-IP", "3-Tier DoH & Real-IP Bypass"),
                subtitle: model.tr(
                    "Control D 4s (VPN Авто) → RethinkDNS 4s (1-хоп VPS в dual) → dns-bs (VPN (БС) Авто) единым logical-or в sing-box и Real-IP фоллбек Mihomo (direct-nameserver-follow-policy: true; Captive/NTP/VoWiFi через system DNS без зависания TUN); Fake-IP 198.18.0.0/15 для веба и Real-IP для Push, VoIP, MIIO (ot.io.mi.com), всех игр, Дзена, Магнита (и exclude_package ru.tander.magnit на Android), DIRECT, подписок и VPS.",
                    "Control D 4s (VPN Auto) → RethinkDNS 4s (1-hop VPS in dual) → dns-bs (VPN (БС) Auto) via single logical-OR in sing-box plus Mihomo Real-IP DoH fallback (direct-nameserver-follow-policy: true; Captive/NTP/VoWiFi via system DNS without TUN stalls); Fake-IP 198.18.0.0/15 for web and Real-IP for Push, VoIP, MIIO (ot.io.mi.com), all games, Dzen, Magnit (+ Android exclude_package ru.tander.magnit), DIRECT, subscriptions & VPS."
                ),
                badge: model.tr("DoH · Фоллбек", "DoH · Failover")
            ),
        ]
        if effectiveMode.usesVps {
            items.append(
                SystemRuleInfoItem(
                    id: "sni_fallback",
                    title: model.tr("Резервный SNI-фоллбек VPS (8444/tcp)", "VPS Fallback SNI Transport (8444/tcp)"),
                    subtitle: model.tr(
                        "В 4-ярусном fallback VPS при блокировке основного SNI туннель автоматически переключается на запасной Reality-вход (\(fbSni)) или 2-хоповый резерв.",
                        "Inside the 4-tier VPS fallback, if primary SNI stalls, the tunnel fails over to backup Reality inbound (\(fbSni)) or 2-hop chains."
                    ),
                    badge: store.config.sniFallbackEnabled
                        ? model.tr("Вкл · \(fbSni)", "On · \(fbSni)")
                        : model.tr("Выкл", "Off")
                )
            )
        }
        items.append(
            SystemRuleInfoItem(
                id: "whitelist_fallback",
                title: model.tr("Авто-фоллбек БС (XHTTP / WS / ShadowTLS / Mieru)", "Auto Whitelist (БС) Fallback (XHTTP / WS / ShadowTLS / Mieru)"),
                subtitle: model.tr(
                    "Спец-узлы БС (VLESS + XHTTP + Reality с x-padding-bytes, WebSocket + TLS http/1.1 с проверкой 101, ShadowTLS и Mieru) изолированы от быстрого пула: в Mihomo (Mac по умолчанию, RabbitHole и Clash Mi) работают 3-м уровнем type: fallback в VPN Авто (Быстрый EU → Резерв → БС, 25 с; внутри VPN (БС) Авто — строгий fallback 30 с Mac / 45 с телефон), в sing-box — urltest каждые 3 мин, и доступны в «VPN (БС) Авто → VPS» (#1..#3 на Mac/Android) и «VPN (БС) Авто».",
                    "Dedicated whitelist-bypass (БС) nodes (VLESS + XHTTP + Reality with x-padding-bytes, live-probed WebSocket + TLS http/1.1, ShadowTLS, and Mieru) stay out of the fast pool: in Mihomo (Mac default, RabbitHole & Clash Mi) they act as Tier 3 of type: fallback in VPN Auto (Fast EU → Reserve → БС, 25s; strict 30s Mac / 45s mobile inside VPN (БС) Auto), in sing-box as a 3m urltest, and are selectable as “VPN (БС) Auto → VPS” (#1..#3 on Mac/Android) and “VPN (БС) Auto”."
                ),
                badge: model.tr("БС · Фоллбек", "БС · Fallback")
            )
        )
        items.append(
            SystemRuleInfoItem(
                id: "mobile_oom",
                title: model.tr("Стеки TUN и защита от 50 МБ OOM на iOS", "TUN Stacks & iOS 50 MB OOM Defense"),
                subtitle: model.tr(
                    "Mac mixed (mtu 1500, ядро Mihomo по умолчанию, find-process-mode: always, страж 20 с) · iPhone RabbitHole / Clash Mi mips (mtu 1280, ≤14 узлов и до 5 БС, find-process-mode: off, восстановление устаревших Fake-IP 198.18.x.x по SNI/Host в mihomo-ios.yaml) · iPhone SFI system (mtu 1400, ≤28 узлов, sing-box-ios.json через Caddy @sb_ios/@mh_ios) · Android gvisor (mtu 1400, find-process-mode: always / find_process: true) · полный контур VK без блокировки рекламы и не-.ru РФ-банков.",
                    "Mac mixed (mtu 1500, Mihomo default core, find-process-mode: always & 20s guard) · iPhone RabbitHole / Clash Mi mips (mtu: 1280, ≤14 proxies & up to 5 БС, find-process-mode: off, stale 198.18.x.x Fake-IP SNI/Host recovery in mihomo-ios.yaml) · iPhone SFI system (mtu 1400, ≤28 nodes, sing-box-ios.json via Caddy @sb_ios/@mh_ios) · Android gvisor (mtu 1400, find-process-mode: always / find_process: true) · full VK ecosystem without ad-blocking & non-.ru RF banking domains."
                ),
                badge: model.tr("Авто · iOS / Android", "Auto · iOS / Android")
            )
        )
        let hasTorNodes = effectiveMode.usesVpn && store.hasCachedTorrentNodes(for: selectedProfile.id)
        items.append(
            SystemRuleInfoItem(
                id: "bittorrent_torrents",
                title: model.tr("Защита от торрент-блокировок (BitTorrent / P2P)", "BitTorrent / P2P Ban Protection"),
                subtitle: hasTorNodes
                    ? model.tr(
                        "Многослойная защита от утечек (протокол bittorrent, трекеры и DHT, порты 6881–6999/8621/51413, клиенты на Mac вроде qBittorrent/Transmission/TorrServer/Ace Link и package_name на Android/ТВ) направляется в «Торренты»: доступны «VPN Торренты Авто», ручной пресет «VPN Торренты», REJECT или осознанный DIRECT — без выхода на обычные VPN и личный VPS.",
                        "Multi-layer leak defense (bittorrent protocol, DHT & trackers, ports 6881–6999/8621/51413, Mac clients such as qBittorrent/Transmission/TorrServer/Ace Link, and Android/TV package_name) routes to “Torrents”: restricted to “VPN Torrents Auto”, manual “VPN Torrents”, REJECT, or deliberate DIRECT — never regular VPN or personal VPS."
                    )
                    : model.tr(
                        "В активных подписках нет P2P-узлов (или выбран режим «Только VPS») — пресеты «VPN Торренты Авто» и «VPN Торренты» скрыты, весь BitTorrent/P2P-трафик (протокол, DHT, трекеры, порты 6881–6999, процессы Mac и package_name на Android/ТВ) автоматически блокируется через REJECT (если вручную не выбран DIRECT).",
                        "No P2P/Torrent nodes exist in active subscriptions (or VPS-only mode is active) — “VPN Torrents Auto” and “VPN Torrents” are hidden and all BitTorrent/P2P traffic (protocol, DHT, trackers, ports 6881–6999, Mac processes, and Android/TV package_name) fails closed to REJECT automatically unless DIRECT is selected manually."
                    ),
                badge: hasTorNodes
                    ? model.localizedGroupName("🧲 Торренты")
                    : "\(model.localizedGroupName("🧲 Торренты")) · REJECT"
            )
        )
        return items
    }

    private var geoSystemRuleItems: [SystemRuleInfoItem] {
        let miHomeRoute = effectiveMode.usesVpn
            ? model.localizedGroupName("VPN Авто")
            : (effectiveMode.usesVps ? model.localizedGroupName("VPS") : "DIRECT")
        var items: [SystemRuleInfoItem] = [
            SystemRuleInfoItem(
                id: "global_streaming",
                title: model.tr("Глобальный стриминг, медиа и SaaS", "Global Streaming, Media & SaaS"),
                subtitle: model.tr(
                    "YouTube (googlevideo.com), Instagram (instagr.am, ig.me), Facebook (facebook.net, fb.com, fb.me, fb.watch, fb.gg, m.me, meta.com), Google Фото/Диск, Twitch, Figma, Miro, Notion, LinkedIn, X — жёстко привязаны к «Мир» поверх баз стран.",
                    "YouTube (googlevideo.com), Instagram (instagr.am, ig.me), Facebook (facebook.net, fb.com, fb.me, fb.watch, fb.gg, m.me, meta.com), Google Photos/Drive, Twitch, Figma, Miro, Notion, LinkedIn & X locked to World above country lists."
                ),
                badge: model.localizedGroupName("🌍 Мир")
            ),
            SystemRuleInfoItem(
                id: "youtube_static_1hop",
                title: model.tr("Публичная статика и обложки CDN (1-хоп быстрый пул)", "Public Static Thumbnails & Asset CDNs (1-Hop Fast Route)"),
                subtitle: model.tr(
                    "ytimg.com, ggpht.com, app-site-association.cdn-apple.com (Universal Links), static.xx.fbcdn.net, static-cdn.jtvnw.net, pbs.twimg.com, cdn.discordapp.com, i.scdn.co, i.redd.it, avatars.githubusercontent.com, upload.wikimedia.org и mzstatic.com идут в быстрый 1-хоп без 2-хоповой цепочки (Instagram/Meta, Google Фото, LinkedIn, видеопотоки и API остаются на VPS в «Мир»).",
                    "ytimg.com, ggpht.com, app-site-association.cdn-apple.com (Universal Links), static.xx.fbcdn.net, static-cdn.jtvnw.net, pbs.twimg.com, cdn.discordapp.com, i.scdn.co, i.redd.it, avatars.githubusercontent.com, upload.wikimedia.org & mzstatic.com route via 1-hop bypassing 2-hop chains while Instagram/Meta, Google Photos, LinkedIn, video streams & APIs stay on World VPS."
                ),
                badge: miHomeRoute
            ),
            SystemRuleInfoItem(
                id: "mi_home_1hop",
                title: model.tr("Xiaomi Mi Home (1-хоп)", "Xiaomi Mi Home (1-Hop)"),
                subtitle: model.tr(
                    "io.mi.com, mi-img.com, miot-spec.org, fds.api.xiaomi.com и account.xiaomi.com идут в 1 хоп без 2-хоповой цепочки «Мир».",
                    "io.mi.com, mi-img.com, miot-spec.org, fds.api.xiaomi.com & account.xiaomi.com route directly over 1-hop instead of the 2-hop World chain."
                ),
                badge: miHomeRoute
            ),
            SystemRuleInfoItem(
                id: "built_in_games",
                title: model.tr("Игровой netcode · Real-IP и боевые порты", "Game Netcode · Real-IP & Battle Ports"),
                subtitle: model.tr(
                    "Домены Steam и игр профиля (вкл. MLBB/Moonton без пересечения с TikTok CDN) получают Real-IP (минуют Fake-IP; локальный DNS при DIRECT), а вырезанные под бои UDP/TCP-порты (без 5060–5061, 5222–5223, 5228–5230, 5242–5243, 5349, 5432, 6881–6999, 7882) + процессы Android/Mac и остаточный не-443 UDP 1–49151 (ниже 49152–65535 для «Звонки Авто») перед MATCH идут в «Игры» (sniff 50ms, tolerance: 150).",
                    "Steam and profile game domains (incl. MLBB/Moonton without TikTok CDN overlap) always use Real-IP DNS, while carved battle UDP/TCP ports (excluding 5060–5061, 5222–5223, 5228–5230, 5242–5243, 5349, 5432, 6881–6999, 7882) + Android/Mac processes and remaining non-443 UDP 1–49151 (below 49152–65535 Calls Auto) before MATCH route to Games (50ms sniff, tolerance: 150)."
                ),
                badge: model.localizedGroupName("🎮 Игры")
            ),
        ]
        for dc in selectedProfile.normalizedDirections {
            let catTag = ConfigStore.categoryTag(forDirection: dc) ?? dc
            let catLabel = model.localizedGroupName(catTag)
            let codeLower = dc.lowercased()
            let directLock = selectedProfile.isDirectForbidden(for: dc)
            items.append(
                SystemRuleInfoItem(
                    id: "dir_blocked_\(codeLower)",
                    title: model.tr("Заблокированные ресурсы · \(model.countryDisplayName(for: dc))", "Blocked Resources · \(model.countryDisplayName(for: dc))"),
                    subtitle: model.tr(
                        effectiveMode.usesVps
                            ? "Чистая база \(codeLower)-blocked (.mrs / .srs, цензурные списки без банков) всегда уходит в обход через «Мир»."
                            : "Встроенный чистый список \(codeLower)-blocked (цензурные домены без банков; полный набор на Mac/.zip собирает rules_sync) всегда уходит через «Мир».",
                        effectiveMode.usesVps
                            ? "Clean \(codeLower)-blocked (.mrs / .srs, censorship list without bank false positives) always bypasses via World."
                            : "Built-in clean \(codeLower)-blocked domain baseline (without bank false positives; full local/archive set compiled by rules_sync) always bypasses via World."
                    ),
                    badge: model.localizedGroupName("🌍 Мир")
                )
            )
            let localDetailsRu: String = {
                switch dc {
                case "RU":
                    return "Домены .ru / category-ru + geoip-ru (только TCP; в т.ч. полный контур VK, Дзен, Магнит, доставки/такси и не-.ru РФ-банки)"
                case "AZ":
                    return "Базы az-domains + geoip-az (только TCP; в т.ч. birmarket.az, ozio.az, arazmarket.az, umico.az, m10.az, baku.ws)"
                default:
                    return "Базы \(codeLower)-domains + geoip-\(codeLower) (только TCP)"
                }
            }()
            let localDetailsEn: String = {
                switch dc {
                case "RU":
                    return ".ru / category-ru + geoip-ru (TCP-only; incl. full VK contour, Dzen, Magnit, local taxis/deliveries & non-.ru RF banks)"
                case "AZ":
                    return "az-domains + geoip-az (TCP-only; incl. birmarket.az, ozio.az, arazmarket.az, umico.az, m10.az, baku.ws)"
                default:
                    return "\(codeLower)-domains + geoip-\(codeLower) rule-sets (TCP-only)"
                }
            }()
            items.append(
                SystemRuleInfoItem(
                    id: "dir_local_\(codeLower)",
                    title: model.tr("Локальные домены и GeoIP · \(model.countryDisplayName(for: dc))", "Domestic Domains & GeoIP · \(model.countryDisplayName(for: dc))"),
                    subtitle: model.tr(
                        "\(localDetailsRu) · \(directLock ? "Запретить DIRECT: Вкл" : "DIRECT разрешён").",
                        "\(localDetailsEn) · \(directLock ? "Forbid DIRECT: On" : "DIRECT allowed")."
                    ),
                    badge: catLabel
                )
            )
        }
        return items
    }

    private var bypassSystemRuleItems: [SystemRuleInfoItem] {
        var items: [SystemRuleInfoItem] = [
            SystemRuleInfoItem(
                id: "lan_dev",
                title: model.tr("Локальная сеть, AirDrop и localhost", "Local Network, AirDrop & localhost"),
                subtitle: model.tr(
                    "*.local, *.lan, localhost, host.docker.internal, RFC1918, broadcast 255.255.255.255 и multicast 224.0.0.0/4 (MIIO/mDNS) · Обход LAN: \(selectedProfile.lanBypass ? "Вкл" : "Выкл").",
                    "*.local, *.lan, localhost, host.docker.internal, RFC1918, broadcast 255.255.255.255 & multicast 224.0.0.0/4 (MIIO/mDNS) · LAN Bypass: \(selectedProfile.lanBypass ? "On" : "Off")."
                ),
                badge: "DIRECT"
            ),
            SystemRuleInfoItem(
                id: "captive_ntp",
                title: model.tr("Captive-порталы Wi‑Fi, время и VoWiFi", "Wi‑Fi Captive Portals, NTP & VoWiFi"),
                subtitle: model.tr(
                    "captive.apple.com, connectivitycheck.*, connect.rom.miui.com, NTP (123/udp) и операторский VoWiFi/IMS (500, 4500/udp).",
                    "captive.apple.com, connectivitycheck.*, connect.rom.miui.com, NTP (123/udp) & carrier VoWiFi/IMS (500, 4500/udp)."
                ),
                badge: "DIRECT"
            ),
            SystemRuleInfoItem(
                id: "sub_vps_hosts",
                title: model.tr(
                    effectiveMode.usesVps ? "Обновление подписок и баз правил на VPS" : "Обновление подписок и облачных баз правил",
                    effectiveMode.usesVps ? "Subscription & VPS Rule-Set Fetches" : "Subscription & Remote Rule-Set Fetches"
                ),
                subtitle: model.tr(
                    effectiveMode.usesVps
                        ? "Коммерческие подписки обновляются через активный туннель (Мир) и получают Real-IP DNS, а мобильные базы .srs/.mrs с твоего VPS грузятся в обход петли через VPN Авто."
                        : "Коммерческие подписки обновляются через «Мир» с Real-IP DNS, а базы category-ru и geoip-* в автономных мобильных конфигах загружаются с GitHub через VPN Авто.",
                    effectiveMode.usesVps
                        ? "Commercial subscription URLs refresh over World with Real-IP DNS, while mobile .srs/.mrs rule-sets hosted on your VPS fetch via VPN Auto without hairpin loops."
                        : "Commercial subscriptions refresh over World with Real-IP DNS, while category-ru and geoip-* in standalone mobile configs load from GitHub via VPN Auto."
                ),
                badge: model.localizedGroupName("VPN Авто")
            ),
        ]
        if effectiveMode.usesVps {
            items.append(
                SystemRuleInfoItem(
                    id: "vps_ssh",
                    title: model.tr("Прямое SSH-управление своим VPS", "Direct SSH Management to Personal VPS"),
                    subtitle: model.tr(
                        "Порт 22/tcp к IP и домену твоего VPS на Mac всегда идёт напрямую, чтобы SSH и синхронизация не разрывались при рестарте ядра.",
                        "Port 22/tcp to your VPS IP and domain on Mac stays direct so SSH and profile sync survive core restarts."
                    ),
                    badge: "DIRECT"
                )
            )
        }
        return items
    }

    private func tabSubtitleHint(_ tab: RulesTab) -> String {
        switch tab {
        case .games:
            return model.tr(
                "Например: riotgames.com, steampowered.com, roblox.com. Домены попадают в категорию «Игры».",
                "Examples: riotgames.com, steampowered.com, roblox.com. Matched domains use the Games category."
            )
        case .otherRules:
            return model.tr(
                "Высший приоритет: переопределяет автоматические базы стран и категории маршрутизации.",
                "Highest priority: overrides automatic country and category routing lists."
            )
        case .countries:
            let names = selectedProfile.normalizedDirections.map { model.countryDisplayName(for: $0) }
            if names.isEmpty {
                return model.tr(
                    "Домены, принудительно направляемые в выбранную страну.",
                    "Domains forced into enabled country routing categories."
                )
            }
            return model.tr(
                "Домены, принудительно направляемые в категории стран (\(names.joined(separator: ", "))).",
                "Domains forced into enabled country categories (\(names.joined(separator: ", ")))."
            )
        case .direct:
            return model.tr(
                "Локальные и доверенные адреса, всегда идущие напрямую без прокси и VPN.",
                "Trusted or local domains that always bypass all proxies and VPNs."
            )
        case .reject:
            return model.tr(
                "Трекеры, телеметрия и нежелательные домены для полной блокировки на уровне ядра.",
                "Trackers, telemetry and unwanted domains blocked directly at core level."
            )
        case .system:
            return model.tr(
                "Встроенные правила ядра (звонки, блокировка IPv6/QUIC, фоллбеки SNI/DoH, базы стран и системный обход). Генерируются автоматически по настройкам профиля — только для просмотра.",
                "Built-in core rules (VoIP calls, IPv6/QUIC leak blocks, SNI/DoH fallbacks, country rule-sets, and system bypass). Auto-generated from your profile settings — read-only."
            )
        case .push:
            return model.tr(
                "Встроенные Push-уведомления (Apple APNs, Google FCM, Xiaomi/Huawei/Samsung, WebPush и VK/RuStore). Обходят браузерный QUIC REJECT и управляются маршрутом «Push» (только для просмотра).",
                "Built-in push notification endpoints (Apple APNs, Google FCM, Xiaomi/Huawei/Samsung, WebPush & VK/RuStore). Stay above QUIC REJECT and follow the “Push” route (read-only)."
            )
        }
    }

    private func targetFilter(for tab: RulesTab, entry: CustomRuleEntry) -> Bool {
        let norm = ConfigStore.normalizeLegacyRoute(entry.target)
        switch tab {
        case .otherRules:
            if norm == "DIRECT" || norm == "REJECT" { return false }
            if let dc = ConfigStore.directionCode(forCategoryTag: norm),
               selectedProfile.normalizedDirections.contains(dc) {
                return false
            }
            return true
        case .countries:
            if let dc = ConfigStore.directionCode(forCategoryTag: norm) {
                return selectedProfile.normalizedDirections.contains(dc)
            }
            return false
        case .direct:
            return norm == "DIRECT"
        case .reject:
            return norm == "REJECT"
        case .games, .system, .push:
            return false
        }
    }

    @ViewBuilder
    private func contentForTab(_ tab: RulesTab) -> some View {
        switch tab {
        case .games: gamesTabContent()
        case .otherRules: rulesListContent(.otherRules)
        case .countries: rulesListContent(.countries)
        case .direct: rulesListContent(.direct)
        case .reject: rulesListContent(.reject)
        case .system: systemTabContent()
        case .push: pushTabContent()
        }
    }

    var body: some View {
        contentForTab(holder.selectedRulesTab)
            .animation(.easeOut(duration: 0.14), value: holder.selectedRulesTab)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: selectedProfile.id) { _, _ in
                if !availRuleTabs.contains(holder.selectedRulesTab) {
                    holder.selectedRulesTab = .games
                }
            }
            .onChange(of: selectedProfile.normalizedDirections) { _, _ in
                if !availRuleTabs.contains(holder.selectedRulesTab) {
                    holder.selectedRulesTab = .games
                }
            }
    }

    @ViewBuilder
    private func gamesTabContent() -> some View {
        let games = holder.effectiveGames(for: selectedProfile)
        let enabledGamesCount = games.filter(\.enabled).count
        if games.isEmpty {
            CenteredEmptyState(
                systemImage: "gamecontroller",
                title: model.tr("Список игр пуст", "No Games Added"),
                subtitle: tabSubtitleHint(.games)
            ) {
                Button(action: { holder.openNewRuleModal() }) {
                    Text(model.tr("Добавить игру", "Add Game"))
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        } else {
            Form {
                Section {
                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Совет по маршруту для «Игры»", "Recommended Route for Games"),
                            subtitle: model.tr(
                                "• Без блокировки (MLBB, Steam, CS2, Dota 2, PUBG, Genshin): выбирай для категории «Игры» маршрут DIRECT — домены получают Real-IP через локальный DNS, а боевые UDP/TCP-порты (4001–4009, 5000–5700, 7000–7881, 7883–8010, 9000–9010, 9443, 9992, 10003, 27000–27250, 30000–31000) и весь остаточный не-443 UDP 1–49151 перед MATCH (ниже 49152–65535 для «Звонки Авто») универсально идут с тем же IP, что и лобби (держи Telegram P2P = Никто и WhatsApp Защитить IP = ВКЛ).\n• С блокировкой в регионе (Brawl Stars, Roblox и др.): выбирай статичный 1-хоповый «VPN Игры» (или «VPN Игры Авто» на Mac), но не 2-хоповую цепочку «VPN Авто → VPS».",
                                "• Unblocked games (MLBB, Steam, CS2, Dota 2, PUBG, Genshin): set the Games category to DIRECT — domains resolve via Real-IP local DNS and carved battle UDP/TCP ports (4001–4009, 5000–5700, 7000–7881, 7883–8010, 9000–9010, 9443, 9992, 10003, 27000–27250, 30000–31000) plus remaining non-443 raw UDP 1–49151 before MATCH (below 49152–65535 Calls Auto) keep the exact same IP as the lobby (keep Telegram P2P = Never & WhatsApp Protect IP = ON).\n• Region-blocked games (Brawl Stars, Roblox): pick a single-hop static “VPN Games” node (or “VPN Games Auto” on Mac), never the 2-hop “VPN Auto → VPS” chain."
                            )
                        )
                    }
                } header: {
                    SectionHeaderText(model.tr("Сетевой режим игр · Real-IP", "Game Netcode · Real-IP"))
                }

                Section {
                    ForEach(games) { g in
                        CardRow {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(g.name)
                                    .font(.body)
                                Text(g.domains.joined(separator: ", "))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .opacity(g.enabled ? 1.0 : 0.45)
                        } trailing: {
                            HStack(alignment: .center, spacing: 6) {
                                ActionIconButton(
                                    systemImage: "pencil",
                                    helpText: model.tr("Редактировать", "Edit")
                                ) {
                                    holder.openEditGameModal(g)
                                }

                                ActionIconButton(
                                    systemImage: "trash",
                                    helpText: model.tr("Удалить", "Delete")
                                ) {
                                    let ok = confirmDialog(
                                        title: model.tr("Удалить «\(g.name)»?", "Delete «\(g.name)»?"),
                                        message: model.tr("Домены этой игры (\(g.domains.joined(separator: ", "))) будут удалены.", "Domains for this game will be removed."),
                                        confirmTitle: model.tr("Удалить", "Delete"),
                                        cancelTitle: model.tr("Отмена", "Cancel"),
                                        destructive: true
                                    )
                                    if ok {
                                        DustDisintegrateBurst.triggerAtMouse(in: holder.mainWindow)
                                        withAnimation(.snappy(duration: 0.26)) {
                                            holder.mutateStagedRules(for: selectedProfile) { games, _ in
                                                games.removeAll { $0.id == g.id }
                                            }
                                        }
                                    }
                                }

                                NativeTahoeSwitch(
                                    isOn: Binding(
                                        get: { g.enabled },
                                        set: { newVal in
                                            holder.mutateStagedRules(for: selectedProfile) { games, _ in
                                                if let gi = games.firstIndex(where: { $0.id == g.id }) {
                                                    games[gi].enabled = newVal
                                                }
                                            }
                                        }
                                    )
                                )
                                .padding(.leading, 4)
                                .help(model.tr(g.enabled ? "Выключить игру" : "Включить игру", g.enabled ? "Disable game" : "Enable game"))
                            }
                        }
                        .transition(.blurReplace)
                    }
                } header: {
                    let countText = enabledGamesCount == games.count ? "\(games.count)" : "\(enabledGamesCount) / \(games.count)"
                    SectionHeaderText(model.tr("Игры · \(countText)", "Games · \(countText)"))
                } footer: {
                    SectionFooterText(tabSubtitleHint(.games))
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder
    private func rulesListContent(_ tab: RulesTab) -> some View {
        let filtered = holder.effectiveRules(for: selectedProfile).filter { targetFilter(for: tab, entry: $0) }
        let enabledRulesCount = filtered.filter(\.enabled).count

        if filtered.isEmpty {
            CenteredEmptyState(
                systemImage: "list.bullet.rectangle",
                title: model.tr("Правил пока нет", "No Rules Yet"),
                subtitle: tabSubtitleHint(tab)
            ) {
                Button(action: { holder.openNewRuleModal() }) {
                    Text(model.tr("Добавить правило", "Add Rule"))
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        } else {
            Form {
                Section {
                    ForEach(filtered) { r in
                        let normTarget = ConfigStore.normalizeLegacyRoute(r.target)
                        let targetFlag = model.countryFlagCode(forCategoryOrTarget: normTarget)
                        CardRow {
                            HStack(alignment: .center, spacing: 10) {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 8) {
                                        Text(r.value)
                                            .font(.body)
                                            .lineLimit(1)
                                        Text(r.matchType)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(.quaternary, in: .capsule)
                                            .fixedSize()
                                    }
                                    if !r.note.isEmpty {
                                        Text(r.note)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .opacity(r.enabled ? 1.0 : 0.45)
                        } trailing: {
                            HStack(alignment: .center, spacing: 6) {
                                if tab == .countries || (tab == .otherRules && normTarget != "⭐ Исключения") {
                                    HStack(spacing: 6) {
                                        if let fc = targetFlag {
                                            FlagpackIconView(code: fc)
                                        }
                                        Text(model.localizedGroupName(normTarget))
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                    }
                                    .opacity(r.enabled ? 1.0 : 0.45)
                                    .padding(.trailing, 10)
                                }

                                ActionIconButton(
                                    systemImage: "pencil",
                                    helpText: model.tr("Редактировать", "Edit")
                                ) {
                                    holder.openEditRuleModal(r)
                                }
                                ActionIconButton(
                                    systemImage: "trash",
                                    helpText: model.tr("Удалить", "Delete")
                                ) {
                                    let ok = confirmDialog(
                                        title: model.tr("Удалить правило «\(r.value)»?", "Delete rule «\(r.value)»?"),
                                        message: model.tr("Правило (\(r.matchType) → \(model.localizedGroupName(normTarget))) будет удалено.", "This rule will be removed."),
                                        confirmTitle: model.tr("Удалить", "Delete"),
                                        cancelTitle: model.tr("Отмена", "Cancel"),
                                        destructive: true
                                    )
                                    if ok {
                                        DustDisintegrateBurst.triggerAtMouse(in: holder.mainWindow)
                                        withAnimation(.snappy(duration: 0.26)) {
                                            holder.mutateStagedRules(for: selectedProfile) { _, rules in
                                                rules.removeAll { $0.id == r.id }
                                            }
                                        }
                                    }
                                }

                                NativeTahoeSwitch(
                                    isOn: Binding(
                                        get: { r.enabled },
                                        set: { newVal in
                                            holder.mutateStagedRules(for: selectedProfile) { _, rules in
                                                if let ri = rules.firstIndex(where: { $0.id == r.id }) {
                                                    rules[ri].enabled = newVal
                                                }
                                            }
                                        }
                                    )
                                )
                                .padding(.leading, 4)
                                .help(model.tr(r.enabled ? "Выключить правило" : "Включить правило", r.enabled ? "Disable rule" : "Enable rule"))
                            }
                        }
                        .transition(.blurReplace)
                    }
                } header: {
                    let countText = enabledRulesCount == filtered.count ? "\(filtered.count)" : "\(enabledRulesCount) / \(filtered.count)"
                    SectionHeaderText("\(tab.title(model.lang)) · \(countText)")
                } footer: {
                    SectionFooterText(tabSubtitleHint(tab))
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder
    private func systemRuleRow(_ item: SystemRuleInfoItem) -> some View {
        CardRow {
            StatusRowLabel(
                title: item.title,
                subtitle: item.subtitle,
                infoMessage: item.infoMessage
            )
        } trailing: {
            Text(item.badge)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.quaternary, in: .capsule)
                .fixedSize()
        }
    }

    @ViewBuilder
    private func systemTabContent() -> some View {
        let voipItems = voipSystemRuleItems
        let protItems = protectionSystemRuleItems
        let geoItems = geoSystemRuleItems
        let bypassItems = bypassSystemRuleItems
        Form {
            Section {
                ForEach(voipItems) { item in
                    systemRuleRow(item)
                }
            } header: {
                SectionHeaderText(model.tr("Звонки и мессенджеры (VoIP) · \(voipItems.count)", "Calls & Messengers (VoIP) · \(voipItems.count)"))
            }

            Section {
                ForEach(protItems) { item in
                    systemRuleRow(item)
                }
            } header: {
                SectionHeaderText(model.tr("Защита от утечек, QUIC и фоллбеки · \(protItems.count)", "Leak Defense, QUIC & Fallbacks · \(protItems.count)"))
            }

            Section {
                ForEach(geoItems) { item in
                    systemRuleRow(item)
                }
            } header: {
                SectionHeaderText(model.tr("Автобазы стран и глобальный стриминг · \(geoItems.count)", "Country Rule-Sets & Global Streaming · \(geoItems.count)"))
            }

            Section {
                ForEach(bypassItems) { item in
                    systemRuleRow(item)
                }
            } header: {
                SectionHeaderText(model.tr("Локальная сеть и системный обход · \(bypassItems.count)", "Local Network & System Bypass · \(bypassItems.count)"))
            } footer: {
                SectionFooterText(tabSubtitleHint(.system))
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func pushTabContent() -> some View {
        Form {
            Section {
                ForEach(pushDomainItems) { item in
                    CardRow {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.domain)
                                .font(.body)
                            Text(item.service)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } trailing: {
                        Text(item.targetLabel)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.quaternary, in: .capsule)
                            .fixedSize()
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Системные Push-сервисы · \(pushDomainItems.count)", "System Push Services · \(pushDomainItems.count)"))
            } footer: {
                SectionFooterText(tabSubtitleHint(.push))
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

private struct AddRuleSheetView: View {
    private enum Field: Hashable {
        case gameName
        case newEntryValue
        case entriesList
    }

    @ObservedObject var model: AppState
    @ObservedObject var store: ConfigStore
    @ObservedObject var holder: MainNavHolder
    let activeTab: RulesTab
    let tabTitle: String
    @Binding var isPresented: Bool

    @State private var gameName: String = ""
    @State private var listEntries: [String] = []
    @State private var selectedEntries: Set<String> = []
    @State private var lastClickedEntryIndex: Int? = nil
    @State private var showAddItemPopover: Bool = false
    @State private var newItemDraft: String = ""
    @State private var popoverValidationError: String = ""
    @State private var matchType: String = "DOMAIN-SUFFIX"
    @State private var countryTarget: String = "🇷🇺 РФ"
    @State private var otherRuleTarget: String = "⭐ Исключения"
    @State private var editTarget: String = "⭐ Исключения"
    @State private var note: String = ""
    @FocusState private var focusedField: Field?

    private var selectedProfile: RoutingProfile {
        store.config.selectedProfile
    }

    private var effectiveMode: RoutingMode {
        store.config.effectiveRoutingMode(for: selectedProfile.routingMode, profileId: selectedProfile.id)
    }

    private var enabledCountryTargets: [(raw: String, label: String)] {
        selectedProfile.normalizedDirections.compactMap { dc in
            guard let cat = ConfigStore.categoryTag(forDirection: dc) else { return nil }
            return (cat, model.localizedGroupName(cat))
        }
    }

    private var isGameMode: Bool {
        if holder.editingGame != nil { return true }
        if holder.editingRule != nil { return false }
        return activeTab == .games
    }

    private var isEditing: Bool {
        holder.editingGame != nil || holder.editingRule != nil
    }

    private var sheetTitle: String {
        if holder.editingGame != nil {
            return model.tr("Редактировать игру", "Edit Game")
        }
        if holder.editingRule != nil {
            return model.tr("Редактировать правило", "Edit Rule")
        }
        switch activeTab {
        case .games: return model.tr("Новая игра", "New Game")
        case .countries: return model.tr("Новое правило · Страна", "New Rule · Country")
        default: return model.tr("Новое правило · \(tabTitle)", "New Rule · \(tabTitle)")
        }
    }

    private var patternPlaceholder: String {
        if isGameMode { return "riotgames.com" }
        switch matchType {
        case "DOMAIN-SUFFIX": return "example.com"
        case "DOMAIN": return "sub.example.com"
        case "DOMAIN-KEYWORD": return "openai"
        case "DOMAIN-REGEX": return "^.*\\.example\\.com$"
        case "IP-CIDR": return "192.168.0.0/16"
        case "PROCESS-NAME": return "curl"
        default: return "example.com"
        }
    }

    private var ruleTypesFooterItems: [(code: String, desc: String)] {
        [
            ("DOMAIN-SUFFIX", model.tr("домен и все его поддомены (example.com)", "domain and all subdomains (example.com)")),
            ("DOMAIN", model.tr("точное совпадение хоста (api.example.com)", "exact hostname match (api.example.com)")),
            ("DOMAIN-KEYWORD", model.tr("любая часть домена по подстроке (google)", "substring anywhere in domain (google)")),
            ("DOMAIN-REGEX", model.tr("регулярное выражение по домену", "regular expression on hostname")),
            ("IP-CIDR", model.tr("подсеть или точный IP-адрес (1.2.3.4/32)", "IPv4/IPv6 subnet or single IP (1.2.3.4/32)")),
            ("PROCESS-NAME", model.tr("имя приложения или процесса macOS (curl)", "macOS app or process name (curl)"))
        ]
    }

    private var otherRuleTargets: [(raw: String, label: String)] {
        var opts: [(String, String)] = [
            ("⭐ Исключения", model.localizedGroupName("⭐ Исключения")),
            ("🌍 Мир", model.localizedGroupName("🌍 Мир"))
        ]
        if effectiveMode.usesVps {
            opts.append(("VPS", model.localizedGroupName("VPS")))
        }
        if effectiveMode.usesVpn {
            opts.append(("VPN Авто", model.localizedGroupName("VPN Авто")))
        }
        return opts
    }

    private var customFallbackEditTargets: [(raw: String, label: String)] {
        guard let curRaw = holder.editingRule?.target else { return [] }
        let cur = ConfigStore.normalizeLegacyRoute(curRaw)
        let known = Set(otherRuleTargets.map(\.0) + enabledCountryTargets.map(\.0) + ["DIRECT", "REJECT"])
        guard !cur.isEmpty, !known.contains(cur) else { return [] }
        return [(cur, model.localizedGroupName(cur))]
    }

    private var resolvedTarget: String {
        if holder.editingRule != nil {
            return ConfigStore.normalizeLegacyRoute(editTarget)
        }
        switch activeTab {
        case .otherRules: return otherRuleTargets.first(where: { $0.raw == otherRuleTarget })?.raw ?? "⭐ Исключения"
        case .countries: return enabledCountryTargets.first(where: { $0.raw == countryTarget })?.raw ?? (enabledCountryTargets.first?.raw ?? "⭐ Исключения")
        case .direct: return "DIRECT"
        case .reject: return "REJECT"
        case .games, .system, .push: return "⭐ Исключения"
        }
    }

    private func destinationTab(forTarget raw: String) -> RulesTab {
        let norm = ConfigStore.normalizeLegacyRoute(raw)
        if norm == "DIRECT" { return .direct }
        if norm == "REJECT" { return .reject }
        if let dc = ConfigStore.directionCode(forCategoryTag: norm),
           selectedProfile.normalizedDirections.contains(dc) {
            return .countries
        }
        return .otherRules
    }

    private var canSubmit: Bool {
        if isGameMode {
            return !gameName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !listEntries.isEmpty
        }
        if activeTab == .countries && holder.editingRule == nil && enabledCountryTargets.isEmpty {
            return false
        }
        return !listEntries.isEmpty
    }

    private static func stripAccidentalUrlSchemeAndPath(_ raw: String, trimWildcardPrefix: Bool) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = s.lowercased()
        if lower.hasPrefix("https://") {
            s = String(s.dropFirst("https://".count))
        } else if lower.hasPrefix("http://") {
            s = String(s.dropFirst("http://".count))
        } else if let idx = s.range(of: "://") {
            s = String(s[idx.upperBound...])
        }
        if let slash = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            s = String(s[..<slash])
        }
        if let atIdx = s.lastIndex(of: "@") {
            s = String(s[s.index(after: atIdx)...])
        }
        if !s.hasPrefix("[") {
            if let colon = s.lastIndex(of: ":"), Int(s[s.index(after: colon)...]) != nil {
                s = String(s[..<colon])
            }
        }
        if trimWildcardPrefix {
            while s.hasPrefix("*.") { s = String(s.dropFirst(2)) }
            while s.hasPrefix(".") { s = String(s.dropFirst()) }
        }
        while s.hasSuffix(".") { s = String(s.dropLast()) }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func validatedRuleToken(_ raw: String, for type: String? = nil, silent: Bool = false) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let activeType = type ?? matchType
        if isGameMode || activeType == "DOMAIN-SUFFIX" || activeType == "DOMAIN" {
            let cleaned = Self.stripAccidentalUrlSchemeAndPath(trimmed, trimWildcardPrefix: isGameMode || activeType == "DOMAIN-SUFFIX")
            guard !cleaned.isEmpty, !cleaned.contains(where: { $0.isWhitespace }) else {
                if !silent {
                    popoverValidationError = model.tr("Укажи корректный домен без пробелов (например example.com)", "Enter a valid domain without spaces (e.g. example.com)")
                }
                return nil
            }
            return cleaned.lowercased()
        }
        switch activeType {
        case "DOMAIN-KEYWORD":
            let cleaned = Self.stripAccidentalUrlSchemeAndPath(trimmed, trimWildcardPrefix: false)
            guard !cleaned.isEmpty, !cleaned.contains(where: { $0.isWhitespace }) else {
                if !silent {
                    popoverValidationError = model.tr("Ключевое слово не должно содержать пробелов или путей", "Keyword cannot contain spaces or paths")
                }
                return nil
            }
            return cleaned.lowercased()
        case "DOMAIN-REGEX":
            do {
                _ = try NSRegularExpression(pattern: trimmed, options: [])
                return trimmed
            } catch {
                if !silent {
                    popoverValidationError = model.tr("Ошибка в регулярном выражении (проверь скобки и синтаксис)", "Invalid regular expression syntax")
                }
                return nil
            }
        case "IP-CIDR", "IP-CIDR6":
            let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            if parts.count == 1 {
                if IPv4Address(trimmed) != nil { return "\(trimmed)/32" }
                if IPv6Address(trimmed) != nil { return "\(trimmed)/128" }
            } else if parts.count == 2, let prefix = Int(parts[1]) {
                if IPv4Address(parts[0]) != nil && (0...32).contains(prefix) { return "\(parts[0])/\(prefix)" }
                if IPv6Address(parts[0]) != nil && (0...128).contains(prefix) { return "\(parts[0])/\(prefix)" }
            }
            if !silent {
                popoverValidationError = model.tr("Укажи корректный IP или CIDR (например 203.0.113.0/24 или 2001:db8::/32)", "Enter a valid IP or CIDR (e.g. 203.0.113.0/24 or 2001:db8::/32)")
            }
            return nil
        case "PROCESS-NAME":
            return trimmed
        default:
            return trimmed
        }
    }

    private func commitPopoverEntry() {
        popoverValidationError = ""
        let isRegex = !isGameMode && matchType == "DOMAIN-REGEX"
        let splitTokens = newItemDraft
            .split(whereSeparator: { isRegex ? ($0 == "\n" || $0 == "\r") : ($0 == "," || $0 == "\n" || $0 == "\r") })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !splitTokens.isEmpty else { return }
        var validated: [String] = []
        for tok in splitTokens {
            guard let normalized = validatedRuleToken(tok) else { return }
            validated.append(normalized)
        }
        for tok in validated {
            if !listEntries.contains(tok) {
                listEntries.append(tok)
            }
        }
        newItemDraft = ""
        popoverValidationError = ""
        showAddItemPopover = false
    }

    private func removeSelectedListEntries() {
        guard !selectedEntries.isEmpty else { return }
        listEntries.removeAll { selectedEntries.contains($0) }
        selectedEntries.removeAll()
        lastClickedEntryIndex = nil
    }

    private var listHeight: CGFloat {
        let rows = max(listEntries.count, 1)
        return min(max(CGFloat(rows) * 30, 34), 150)
    }

    @ViewBuilder
    private var peelListSection: some View {
        let secTitle = isGameMode
            ? model.tr("Домены", "Domains")
            : model.tr("Значения", "Values")
        let infoTitle = secTitle
        let infoMessage = isGameMode
            ? model.tr(
                "Указывай корневые домены без https:// (например riotgames.com) — поддомены подключаются автоматически. Можно вставить сразу несколько через запятую.",
                "Add root domains without https:// (e.g. riotgames.com) — subdomains match automatically. Comma-separated paste is supported."
            )
            : ruleTypesFooterItems.map { "\($0.code) — \($0.desc)" }.joined(separator: "\n")

        Section {
            VStack(spacing: 0) {
                if listEntries.isEmpty {
                    Text(isGameMode
                        ? model.tr("В списке пока нет ни одного домена.", "No domain is on this list yet.")
                        : model.tr("В списке пока нет ни одного значения.", "No value is on this list yet.")
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(listEntries.enumerated()), id: \.element) { idx, entry in
                                let isSelected = selectedEntries.contains(entry)
                                let prevSelected = idx > 0 ? selectedEntries.contains(listEntries[idx - 1]) : false
                                VStack(spacing: 0) {
                                    if idx > 0 {
                                        Divider().opacity((isSelected || prevSelected) ? 0 : 0.35)
                                    }
                                    HStack(spacing: 8) {
                                        Image(systemName: isGameMode ? "globe" : "text.alignleft")
                                            .font(.caption)
                                            .foregroundStyle(isSelected ? Color.white.opacity(0.92) : Color.secondary)
                                            .frame(width: 14)
                                        Text(entry)
                                            .font(.body)
                                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(isSelected ? Color.accentColor : Color.clear)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        let flags = NSEvent.modifierFlags
                                        let isShift = flags.contains(.shift)
                                        let isCmd = flags.contains(.command)
                                        if isShift, let anchor = lastClickedEntryIndex, anchor >= 0, anchor < listEntries.count {
                                            let lo = min(anchor, idx)
                                            let hi = max(anchor, idx)
                                            let rangeItems = Set(listEntries[lo...hi])
                                            if isCmd {
                                                selectedEntries.formUnion(rangeItems)
                                            } else {
                                                selectedEntries = rangeItems
                                            }
                                        } else if isCmd {
                                            if isSelected { selectedEntries.remove(entry) } else { selectedEntries.insert(entry) }
                                            lastClickedEntryIndex = idx
                                        } else {
                                            selectedEntries = [entry]
                                            lastClickedEntryIndex = idx
                                        }
                                        focusedField = .entriesList
                                    }
                                }
                            }
                        }
                    }
                    .frame(height: listHeight)
                    .focusable()
                    .focusEffectDisabled()
                    .focused($focusedField, equals: .entriesList)
                    .onDeleteCommand {
                        removeSelectedListEntries()
                    }
                    .onKeyPress(.delete) {
                        removeSelectedListEntries()
                        return .handled
                    }
                }

                Divider().opacity(0.45)

                HStack(spacing: 4) {
                    Button {
                        newItemDraft = ""
                        popoverValidationError = ""
                        showAddItemPopover.toggle()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(width: 24, height: 18)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(isGameMode
                        ? model.tr("Добавить домен в список", "Add domain to list")
                        : model.tr("Добавить значение в список", "Add value to list"))
                    .popover(isPresented: $showAddItemPopover, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(isGameMode
                                ? model.tr("Добавить домен", "Add Domain")
                                : model.tr("Добавить значение (\(matchType))", "Add Value (\(matchType))")
                            )
                            .font(.headline)

                            TextField("", text: $newItemDraft, prompt: Text(patternPlaceholder))
                                .textFieldStyle(.roundedBorder)
                                .focused($focusedField, equals: .newEntryValue)
                                .frame(width: 260)
                                .onChange(of: newItemDraft) { _, _ in
                                    if !popoverValidationError.isEmpty {
                                        popoverValidationError = ""
                                    }
                                }
                                .onSubmit {
                                    commitPopoverEntry()
                                }

                            if !popoverValidationError.isEmpty {
                                Text(popoverValidationError)
                                    .font(.caption)
                                    .foregroundStyle(StatusPalette.red)
                                    .frame(width: 260, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            HStack {
                                Spacer()
                                Button(model.tr("Отмена", "Cancel")) {
                                    showAddItemPopover = false
                                }
                                .buttonStyle(.bordered)
                                Button(model.tr("Добавить", "Add")) {
                                    commitPopoverEntry()
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(newItemDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                        .padding(14)
                        .onAppear {
                            DispatchQueue.main.async {
                                focusedField = .newEntryValue
                            }
                        }
                    }

                    Button {
                        removeSelectedListEntries()
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(width: 24, height: 18)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(selectedEntries.isEmpty)
                    .help(model.tr("Удалить выбранные строки", "Remove selected rows"))

                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .padding(.horizontal, -10)
            .padding(.vertical, -10)
        } header: {
            HStack(spacing: 6) {
                SectionHeaderText(secTitle)
                PeelInfoButton(title: infoTitle, message: infoMessage)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(sheetTitle)
                    .font(.title3.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 8)

            Form {
                if isGameMode {
                    Section {
                        CardRow {
                            Text(model.tr("Название игры", "Game Name"))
                                .foregroundStyle(.primary)
                        } trailing: {
                            TextField("", text: $gameName, prompt: Text("Valorant"))
                                .textFieldStyle(.plain)
                                .labelsHidden()
                                .multilineTextAlignment(.trailing)
                                .focused($focusedField, equals: .gameName)
                                .padding(.leading, 8)
                                .padding(.vertical, 4)
                                .frame(minWidth: 185, maxWidth: 265)
                        }
                    }
                    peelListSection
                } else {
                    Section {
                        if holder.editingRule != nil {
                            CardRow {
                                Text(model.tr("Маршрут", "Route"))
                                    .foregroundStyle(.primary)
                            } trailing: {
                                HStack(spacing: 8) {
                                    if let fc = model.countryFlagCode(forCategoryOrTarget: editTarget) {
                                        FlagpackIconView(code: fc)
                                    }
                                    Picker("", selection: $editTarget) {
                                        ForEach(customFallbackEditTargets + otherRuleTargets, id: \.raw) { item in
                                            Text(item.label).tag(item.raw)
                                        }
                                        if !enabledCountryTargets.isEmpty {
                                            Divider()
                                            ForEach(enabledCountryTargets, id: \.raw) { item in
                                                Text(item.label).tag(item.raw)
                                            }
                                        }
                                        Divider()
                                        Text(model.tr("Напрямую · DIRECT", "Direct · DIRECT")).tag("DIRECT")
                                        Text(model.tr("Блокировка · REJECT", "Block · REJECT")).tag("REJECT")
                                    }
                                    .labelsHidden()
                                    .fixedSize()
                                }
                            }
                        } else if activeTab == .otherRules {
                            CardRow {
                                Text(model.tr("Маршрут", "Route"))
                                    .foregroundStyle(.primary)
                            } trailing: {
                                Picker("", selection: $otherRuleTarget) {
                                    ForEach(otherRuleTargets, id: \.raw) { item in
                                        Text(item.label).tag(item.raw)
                                    }
                                }
                                .labelsHidden()
                                .fixedSize()
                            }
                        } else if activeTab == .countries {
                            CardRow {
                                Text(model.tr("Страна", "Country"))
                                    .foregroundStyle(.primary)
                            } trailing: {
                                HStack(spacing: 8) {
                                    if let fc = model.countryFlagCode(forCategoryOrTarget: countryTarget) {
                                        FlagpackIconView(code: fc)
                                    }
                                    Picker("", selection: $countryTarget) {
                                        ForEach(enabledCountryTargets, id: \.raw) { item in
                                            Text(item.label).tag(item.raw)
                                        }
                                    }
                                    .labelsHidden()
                                    .fixedSize()
                                }
                            }
                        }

                        CardRow {
                            Text(model.tr("Тип", "Match Type"))
                                .foregroundStyle(.primary)
                        } trailing: {
                            Picker("", selection: $matchType) {
                                ForEach(ConfigStore.ruleMatchTypes, id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                            .fixedSize()
                            .onChange(of: matchType) { _, newType in
                                guard !isGameMode else { return }
                                var valid: [String] = []
                                for tok in listEntries {
                                    if let norm = validatedRuleToken(tok, for: newType, silent: true), !valid.contains(norm) {
                                        valid.append(norm)
                                    }
                                }
                                if valid != listEntries {
                                    listEntries = valid
                                    selectedEntries.removeAll()
                                    lastClickedEntryIndex = nil
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text(model.tr("Комментарий", "Note"))
                                .foregroundStyle(.primary)
                            TextField(
                                "",
                                text: $note,
                                prompt: Text(model.tr("Опционально — пояснение к правилу", "Optional — note about this rule")),
                                axis: .vertical
                            )
                            .textFieldStyle(.plain)
                            .labelsHidden()
                            .multilineTextAlignment(.leading)
                            .lineLimit(2...4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 2)
                    }
                    peelListSection
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: isGameMode ? 240 : 340, maxHeight: 470)

            Divider()

            HStack(spacing: 10) {
                Spacer()

                Button(model.tr("Отмена", "Cancel")) {
                    isPresented = false
                }
                .keyboardShortcut(.cancelAction)
                .help(model.tr("Закрыть без сохранения (Esc)", "Close without saving (Esc)"))

                Button(
                    isEditing
                        ? model.tr("Сохранить", "Save")
                        : model.tr("Добавить", "Add")
                ) {
                    saveEntry()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
                .help(isEditing
                    ? model.tr("Сохранить изменения в черновик (применится кнопкой ✓)", "Stage rule changes (apply via ✓ toolbar button)")
                    : model.tr("Добавить запись в черновик правил (применится кнопкой ✓)", "Stage entry in rules draft (apply via ✓ toolbar button)"))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .buttonBorderShape(.capsule)
        .frame(width: 470)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            if let firstCountry = enabledCountryTargets.first {
                countryTarget = firstCountry.raw
            }
            otherRuleTarget = "⭐ Исключения"
            if let eg = holder.editingGame {
                gameName = eg.name
                listEntries = eg.domains
            } else if let er = holder.editingRule {
                matchType = er.matchType
                listEntries = er.value.isEmpty ? [] : [er.value]
                editTarget = ConfigStore.normalizeLegacyRoute(er.target)
                note = er.note
            } else {
                listEntries = []
            }
            selectedEntries = []
            lastClickedEntryIndex = nil
            focusedField = nil
            let needCollapseSelection = isEditing
            let focusGameName = isGameMode
            DispatchQueue.main.async {
                if focusGameName {
                    focusedField = .gameName
                    if needCollapseSelection {
                        Self.collapseActiveFieldEditorSelectionToEnd()
                    }
                } else if needCollapseSelection {
                    Self.collapseActiveFieldEditorSelectionToEnd()
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        Self.collapseActiveFieldEditorSelectionToEnd()
                        NSApp.keyWindow?.makeFirstResponder(nil)
                    }
                }
            }
        }
    }

    private static func collapseActiveFieldEditorSelectionToEnd() {
        for win in NSApp.windows where win.isVisible {
            if let tv = win.firstResponder as? NSTextView {
                let end = (tv.string as NSString).length
                tv.setSelectedRange(NSRange(location: end, length: 0))
            }
        }
    }

    private func saveEntry() {
        guard canSubmit else { return }
        if isGameMode {
            let n = gameName.trimmingCharacters(in: .whitespacesAndNewlines)
            holder.mutateStagedRules(for: selectedProfile) { games, _ in
                if let eg = holder.editingGame,
                   let gIdx = games.firstIndex(where: { $0.id == eg.id }) {
                    games[gIdx].name = n
                    games[gIdx].domains = listEntries
                } else {
                    games.append(GameEntry(name: n, domains: listEntries))
                }
            }
        } else {
            var validatedEntries: [String] = []
            for tok in listEntries {
                if let norm = validatedRuleToken(tok, silent: true), !validatedEntries.contains(norm) {
                    validatedEntries.append(norm)
                }
            }
            guard !validatedEntries.isEmpty else {
                listEntries = []
                return
            }
            let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
            let wasEditingRule = (holder.editingRule != nil)
            let targetTab = destinationTab(forTarget: resolvedTarget)
            holder.mutateStagedRules(for: selectedProfile) { _, rules in
                if let er = holder.editingRule,
                   let rIdx = rules.firstIndex(where: { $0.id == er.id }),
                   let firstVal = validatedEntries.first {
                    let keepEnabled = rules[rIdx].enabled
                    rules[rIdx].matchType = matchType
                    rules[rIdx].value = firstVal
                    rules[rIdx].target = resolvedTarget
                    rules[rIdx].note = cleanNote
                    for extraVal in validatedEntries.dropFirst() {
                        rules.insert(
                            CustomRuleEntry(
                                matchType: matchType,
                                value: extraVal,
                                target: resolvedTarget,
                                note: cleanNote,
                                enabled: keepEnabled
                            ),
                            at: 0
                        )
                    }
                } else {
                    for val in validatedEntries.reversed() {
                        rules.insert(
                            CustomRuleEntry(
                                matchType: matchType,
                                value: val,
                                target: resolvedTarget,
                                note: cleanNote
                            ),
                            at: 0
                        )
                    }
                }
            }
            if wasEditingRule && targetTab != holder.selectedRulesTab {
                holder.selectedRulesTab = targetTab
                model.showToast(
                    model.tr(
                        "Правило перенесено в «\(targetTab.title(model.lang))»",
                        "Rule moved to «\(targetTab.title(model.lang))»"
                    )
                )
            }
        }
        isPresented = false
    }
}

