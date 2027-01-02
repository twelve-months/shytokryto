// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import CoreImage.CIFilterBuiltins
import QuartzCore
import ServiceManagement
import SwiftUI

// MARK: - Native CoreImage QR Code Renderer with Centered Client Logo
enum QRLogoKind {
    case none
    case singBox
    case clashMi
    case rabbitHole
}

private final class QRCursorHider {
    static let shared = QRCursorHider()
    private var isHidden = false
    private var scrollCheckPending = false
    private var isLiveScrolling = false
    private var scrollCooldownUntil: TimeInterval = 0
    private var pendingHideWork: DispatchWorkItem?
    private weak var activeView: NSView?
    private var activeViewId: ObjectIdentifier?
    private var localMonitor: Any?
    private var observers: [NSObjectProtocol] = []

    private init() {
        let nc = NotificationCenter.default
        for name in [
            NSApplication.didResignActiveNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.willCloseNotification,
        ] {
            let obs = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.unhideIfNeeded()
            }
            observers.append(obs)
        }
        observers.append(
            nc.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: nil, queue: .main) { [weak self] _ in
                self?.isLiveScrolling = true
                self?.scrollCooldownUntil = ProcessInfo.processInfo.systemUptime + 0.25
                self?.unhideIfNeeded()
            }
        )
        observers.append(
            nc.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: nil, queue: .main) { [weak self] _ in
                self?.isLiveScrolling = false
                self?.scrollCooldownUntil = ProcessInfo.processInfo.systemUptime + 0.25
            }
        )
    }

    func isHiddenFor(_ view: NSView) -> Bool {
        isHidden && activeViewId == ObjectIdentifier(view)
    }

    private func installLocalMonitorIfNeeded() {
        guard localMonitor == nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .scrollWheel, .leftMouseDragged, .rightMouseDragged]
        ) { [weak self] event in
            guard let s = self else { return event }
            if event.type == .scrollWheel {
                s.scrollCooldownUntil = ProcessInfo.processInfo.systemUptime + 0.25
                s.unhideIfNeeded()
                if !s.scrollCheckPending {
                    s.scrollCheckPending = true
                    DispatchQueue.main.async { [weak s] in
                        s?.scrollCheckPending = false
                        s?.checkCursorBounds()
                    }
                }
                return event
            }
            s.checkCursorBounds()
            return event
        }
    }

    func hide(for view: NSView) {
        if isLiveScrolling || ProcessInfo.processInfo.systemUptime < scrollCooldownUntil {
            unhideIfNeeded()
            return
        }
        guard NSApp.isActive, view.window?.isKeyWindow == true else {
            unhideIfNeeded()
            return
        }
        let id = ObjectIdentifier(view)
        if isHidden && activeViewId == id {
            return
        }
        pendingHideWork?.cancel()
        pendingHideWork = nil
        activeView = view
        activeViewId = id
        if isHidden {
            checkCursorBounds()
            return
        }
        let work = DispatchWorkItem { [weak self, weak view] in
            guard let s = self, let v = view else { return }
            s.pendingHideWork = nil
            guard !s.isLiveScrolling,
                  ProcessInfo.processInfo.systemUptime >= s.scrollCooldownUntil,
                  NSApp.isActive,
                  let win = v.window,
                  win.isKeyWindow,
                  s.activeViewId == ObjectIdentifier(v) else {
                s.unhideIfNeeded()
                return
            }
            let boundsInWin = v.convert(v.bounds, to: nil)
            let rectInScreen = win.convertToScreen(boundsInWin).intersection(win.frame)
            guard !rectInScreen.isNull,
                  !rectInScreen.isEmpty,
                  rectInScreen.contains(NSEvent.mouseLocation) else {
                s.unhideIfNeeded()
                return
            }
            if !s.isHidden {
                NSCursor.hide()
                s.isHidden = true
            }
            s.installLocalMonitorIfNeeded()
        }
        pendingHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    func unhide(for view: NSView) {
        let id = ObjectIdentifier(view)
        guard activeViewId == nil || activeViewId == id else { return }
        unhideIfNeeded()
    }

    func unhideIfActiveId(_ id: ObjectIdentifier) {
        guard activeViewId == id else { return }
        unhideIfNeeded()
    }

    func unhideIfNeeded() {
        pendingHideWork?.cancel()
        pendingHideWork = nil
        activeView = nil
        activeViewId = nil
        scrollCheckPending = false
        if let mon = localMonitor {
            NSEvent.removeMonitor(mon)
            localMonitor = nil
        }
        if isHidden {
            NSCursor.unhide()
            isHidden = false
        }
    }

    func checkCursorBoundsIfNeeded() {
        if isHidden {
            checkCursorBounds()
        }
    }

    private func checkCursorBounds() {
        guard isHidden,
              NSApp.isActive,
              let view = activeView,
              let win = view.window,
              win.isKeyWindow else {
            unhideIfNeeded()
            return
        }
        let boundsInWin = view.convert(view.bounds, to: nil)
        let rectInScreen = win.convertToScreen(boundsInWin).intersection(win.frame)
        if rectInScreen.isNull || rectInScreen.isEmpty || !rectInScreen.contains(NSEvent.mouseLocation) {
            unhideIfNeeded()
        }
    }
}

final class QRCardHoverController {
    private final class Coordinator {
        static let shared = Coordinator()

        private struct WeakBox {
            weak var value: QRCardHoverController?
        }

        private var boxes: [WeakBox] = []
        private var exitTimer: Timer?
        private var observers: [NSObjectProtocol] = []

        private init() {
            let nc = NotificationCenter.default
            for name in [
                NSApplication.didResignActiveNotification,
                NSWindow.didResignKeyNotification,
            ] {
                observers.append(
                    nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                        self?.reconcileAll(allowReveal: false)
                    }
                )
            }
            for name in [
                NSApplication.didBecomeActiveNotification,
                NSWindow.didBecomeKeyNotification,
            ] {
                observers.append(
                    nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                        DispatchQueue.main.async { [weak s = self] in
                            s?.reconcileAll(allowReveal: true)
                        }
                    }
                )
            }
        }

        func register(_ controller: QRCardHoverController) {
            let id = ObjectIdentifier(controller)
            boxes.removeAll { $0.value == nil || $0.value.map(ObjectIdentifier.init) == id }
            boxes.append(WeakBox(value: controller))
            reconcileTimer()
        }

        func reconcileAll(allowReveal: Bool) {
            boxes.removeAll { $0.value == nil }
            let snapshot = boxes.compactMap(\.value)
            for c in snapshot {
                c.recomputeEffectiveHover(allowReveal: allowReveal)
            }
            reconcileTimer()
        }

        func reconcileTimer() {
            boxes.removeAll { $0.value == nil }
            let anyHovered = boxes.contains { $0.value?.isCardHovered == true }
            if anyHovered {
                if exitTimer == nil {
                    let t = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
                        guard let s = self else { return }
                        if !QRCardHoverController.isWindowFocusedAndContainsMouse {
                            s.boxes.removeAll { $0.value == nil }
                            let snapshot = s.boxes.compactMap(\.value)
                            for c in snapshot {
                                c.forceBlurAndClearPointer()
                            }
                            s.reconcileTimer()
                        }
                        QRCursorHider.shared.checkCursorBoundsIfNeeded()
                    }
                    RunLoop.main.add(t, forMode: .common)
                    exitTimer = t
                }
            } else if let t = exitTimer {
                t.invalidate()
                exitTimer = nil
            }
        }
    }

    private static var isWindowFocusedAndContainsMouse: Bool {
        guard NSApp.isActive, let keyWin = NSApp.keyWindow else { return false }
        return keyWin.frame.contains(NSEvent.mouseLocation)
    }

    private var isPointerInside: Bool = false
    private(set) var isCardHovered: Bool = false
    var onHoverChanged: ((Bool) -> Void)?

    init() {
        Coordinator.shared.register(self)
    }

    func setCardHovered(_ hovering: Bool) {
        isPointerInside = hovering
        recomputeEffectiveHover(allowReveal: hovering)
    }

    func forceBlurAndClearPointer() {
        isPointerInside = false
        recomputeEffectiveHover(allowReveal: false)
    }

    func recomputeEffectiveHover(allowReveal: Bool = true) {
        let next = allowReveal && isPointerInside && Self.isWindowFocusedAndContainsMouse
        guard isCardHovered != next else { return }
        isCardHovered = next
        onHoverChanged?(next)
        Coordinator.shared.reconcileTimer()
    }
}

struct QRCodeImageView: View {
    let payload: String
    var size: CGFloat = 116
    var showCenterBadge: Bool = true
    var logoKind: QRLogoKind? = nil
    var alwaysVisible: Bool = false
    var hoverController: QRCardHoverController? = nil

    fileprivate final class CachedQRPair {
        let sharp: CGImage
        let blurred: CGImage

        init(sharp: CGImage, blurred: CGImage) {
            self.sharp = sharp
            self.blurred = blurred
        }
    }

    private static let context = CIContext()
    private static let qrCache: NSCache<NSString, CachedQRPair> = {
        let c = NSCache<NSString, CachedQRPair>()
        c.countLimit = 32
        return c
    }()

    private static func loadAssetCGImage(_ name: String) -> CGImage? {
        if let url = Bundle.main.url(forResource: name, withExtension: "png"),
           let img = NSImage(contentsOf: url),
           let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return cg
        }
        if !WORK_DIR_PATH.isEmpty {
            let fallback = URL(fileURLWithPath: WORK_DIR_PATH + "/macos/Assets/\(name).png")
            if let img = NSImage(contentsOf: fallback),
               let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                return cg
            }
        }
        return nil
    }

    private static let singBoxLogo: CGImage? = loadAssetCGImage("singbox-logo")
    private static let clashMiLogo: CGImage? = loadAssetCGImage("clashmi-logo")
    private static let rabbitHoleLogo: CGImage? = loadAssetCGImage("rabbithole-logo")

    private var resolvedLogoKind: QRLogoKind {
        if let explicit = logoKind { return explicit }
        return showCenterBadge ? .singBox : .none
    }

    private var activeLogoCGImage: CGImage? {
        switch resolvedLogoKind {
        case .none: return nil
        case .singBox: return Self.singBoxLogo
        case .clashMi: return Self.clashMiLogo
        case .rabbitHole: return Self.rabbitHoleLogo
        }
    }

    private var accessibilityTitle: String {
        switch resolvedLogoKind {
        case .singBox: return "QR sing-box"
        case .clashMi: return "QR Clash Mi"
        case .rabbitHole: return "QR RabbitHole"
        case .none: return "QR Code"
        }
    }

    private func renderQRPair() -> CachedQRPair? {
        guard !payload.isEmpty else { return nil }
        let key = "\(Int(size)):\(payload)" as NSString
        if let cached = Self.qrCache.object(forKey: key) {
            return cached
        }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "H"
        guard let out = filter.outputImage else { return nil }
        let targetPx = max(256, Int(round(size * 2.0)))
        let intScale = max(2, Int(ceil(Double(targetPx) / max(1.0, Double(out.extent.width)))))
        let scaled = out.transformed(by: CGAffineTransform(scaleX: CGFloat(intScale), y: CGFloat(intScale)))
        guard let cg = Self.context.createCGImage(scaled, from: scaled.extent) else { return nil }
        // Add a white quiet-zone border baked into the bitmap so pre-blur stays soft and clean without edge darkening
        let quietPad = max(12, Int(round(Double(cg.width) * 0.055)))
        let totalW = cg.width + quietPad * 2
        let totalH = cg.height + quietPad * 2
        let sharpCg: CGImage = {
            if let ctx = CGContext(
                data: nil,
                width: totalW,
                height: totalH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))
                ctx.interpolationQuality = .none
                ctx.draw(cg, in: CGRect(x: quietPad, y: quietPad, width: cg.width, height: cg.height))
                if let paddedCg = ctx.makeImage() {
                    return paddedCg
                }
            }
            return cg
        }()

        // Pre-render a lightweight 164x164 blurred QR bitmap once so scrolling never runs a live blur shader
        let blurDim = max(64, Int(round(size)))
        let blurExtent = CGRect(x: 0, y: 0, width: CGFloat(blurDim), height: CGFloat(blurDim))
        let ciSharp = CIImage(cgImage: sharpCg)
        let downX = CGFloat(blurDim) / max(1.0, ciSharp.extent.width)
        let downY = CGFloat(blurDim) / max(1.0, ciSharp.extent.height)
        let ciSmall = ciSharp.transformed(by: CGAffineTransform(scaleX: downX, y: downY))
        let blurFilter = CIFilter.gaussianBlur()
        blurFilter.inputImage = ciSmall.clampedToExtent()
        blurFilter.radius = 7.5
        let blurredCg: CGImage = {
            if let blurredOut = blurFilter.outputImage {
                let whiteBg = CIImage(color: .white).cropped(to: blurExtent)
                let composited = blurredOut.composited(over: whiteBg).cropped(to: blurExtent)
                if let cgOut = Self.context.createCGImage(composited, from: blurExtent) {
                    return cgOut
                }
            }
            return sharpCg
        }()

        let pair = CachedQRPair(sharp: sharpCg, blurred: blurredCg)
        Self.qrCache.setObject(pair, forKey: key)
        return pair
    }

    var body: some View {
        if let pair = renderQRPair() {
            QRCodeLayerRepresentable(
                payloadKey: "\(Int(size)):\(payload)",
                pair: pair,
                logo: activeLogoCGImage,
                logoKind: resolvedLogoKind,
                qrSize: size,
                alwaysVisible: alwaysVisible,
                hoverController: hoverController
            )
            .frame(width: size + 12, height: size + 12)
            .accessibilityLabel(accessibilityTitle)
        }
    }
}

private final class QRCodeLayerNSView: NSView {
    private let sharpLayer = CALayer()
    private let blurredLayer = CALayer()
    private let logoShadowLayer = CALayer()
    private let logoIconLayer = CALayer()

    private var trackingAreaRef: NSTrackingArea?
    private weak var boundHoverController: QRCardHoverController?

    private var didConfigure: Bool = false
    private var qrSize: CGFloat = 164
    private var logoKind: QRLogoKind = .none
    private var hasLogo: Bool = false
    private var alwaysVisible: Bool = false
    private var isCardHovered: Bool = false
    private var isQrHovered: Bool = false
    private var currentPayloadKey: String = ""
    private var currentLogoKind: QRLogoKind? = nil

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize

        if let root = layer {
            root.backgroundColor = NSColor.white.cgColor
            root.cornerRadius = 10
            root.cornerCurve = .continuous
            root.masksToBounds = true
            root.borderWidth = 0.6
            root.borderColor = NSColor.black.withAlphaComponent(0.08).cgColor

            sharpLayer.magnificationFilter = .nearest
            sharpLayer.minificationFilter = .trilinear
            sharpLayer.isOpaque = true
            sharpLayer.contentsGravity = .resizeAspect

            blurredLayer.magnificationFilter = .linear
            blurredLayer.minificationFilter = .trilinear
            blurredLayer.isOpaque = true
            blurredLayer.contentsGravity = .resizeAspect

            logoShadowLayer.backgroundColor = NSColor.white.cgColor
            logoShadowLayer.cornerRadius = 6
            logoShadowLayer.cornerCurve = .continuous
            logoShadowLayer.borderWidth = 0.5
            logoShadowLayer.borderColor = NSColor.black.withAlphaComponent(0.08).cgColor
            logoShadowLayer.shadowColor = NSColor.black.cgColor
            logoShadowLayer.shadowOpacity = 0.08
            logoShadowLayer.shadowRadius = 2.5
            logoShadowLayer.shadowOffset = CGSize(width: 0, height: -0.5)

            logoIconLayer.cornerRadius = 4
            logoIconLayer.cornerCurve = .continuous
            logoIconLayer.masksToBounds = true
            logoIconLayer.magnificationFilter = .linear
            logoIconLayer.minificationFilter = .trilinear
            logoIconLayer.contentsGravity = .resizeAspect

            logoShadowLayer.addSublayer(logoIconLayer)
            root.addSublayer(sharpLayer)
            root.addSublayer(blurredLayer)
            root.addSublayer(logoShadowLayer)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingAreaRef = ta
    }

    override func layout() {
        super.layout()
        layoutSublayers()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBackingScale()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            QRCursorHider.shared.unhide(for: self)
            isQrHovered = false
            applyBlurState(animated: false)
        } else {
            updateBackingScale()
        }
    }

    deinit {
        let id = ObjectIdentifier(self)
        if Thread.isMainThread {
            QRCursorHider.shared.unhideIfActiveId(id)
        } else {
            DispatchQueue.main.async {
                QRCursorHider.shared.unhideIfActiveId(id)
            }
        }
    }

    override func mouseEntered(with event: NSEvent) {
        QRCursorHider.shared.hide(for: self)
        if boundHoverController == nil && !isQrHovered {
            isQrHovered = true
            applyBlurState(animated: true)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        if !QRCursorHider.shared.isHiddenFor(self) {
            QRCursorHider.shared.hide(for: self)
        }
    }

    override func mouseExited(with event: NSEvent) {
        QRCursorHider.shared.unhide(for: self)
        if boundHoverController == nil && isQrHovered {
            isQrHovered = false
            applyBlurState(animated: true)
        }
    }

    func configure(
        payloadKey: String,
        pair: QRCodeImageView.CachedQRPair,
        logo: CGImage?,
        logoKind: QRLogoKind,
        qrSize: CGFloat,
        alwaysVisible: Bool,
        hoverController: QRCardHoverController?
    ) {
        let sizeChanged = !didConfigure || (self.qrSize != qrSize)
        let payloadChanged = !didConfigure || (currentPayloadKey != payloadKey)
        let newHasLogo = (logo != nil)
        let logoChanged = !didConfigure || (currentLogoKind != logoKind) || (hasLogo != newHasLogo) || (newHasLogo && logoIconLayer.contents == nil)
        let alwaysChanged = !didConfigure || (self.alwaysVisible != alwaysVisible)
        let controllerChanged = !didConfigure || (boundHoverController !== hoverController)

        self.qrSize = qrSize
        self.logoKind = logoKind
        self.hasLogo = newHasLogo
        self.alwaysVisible = alwaysVisible

        if payloadChanged {
            currentPayloadKey = payloadKey
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            sharpLayer.contents = pair.sharp
            blurredLayer.contents = pair.blurred
            CATransaction.commit()
        }

        if logoChanged {
            currentLogoKind = logoKind
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            logoShadowLayer.isHidden = !hasLogo
            logoIconLayer.contents = logo
            CATransaction.commit()
        }

        if controllerChanged {
            boundHoverController?.onHoverChanged = nil
            boundHoverController = hoverController
        }
        hoverController?.onHoverChanged = { [weak self] hovering in
            self?.setCardHovered(hovering)
        }
        let nextCardHovered = hoverController?.isCardHovered ?? false
        let cardHoverStateChanged = (isCardHovered != nextCardHovered)
        isCardHovered = nextCardHovered

        if !didConfigure || sizeChanged || logoChanged || payloadChanged {
            updateBackingScale()
            layoutSublayers()
        }
        if !didConfigure || alwaysChanged || controllerChanged || cardHoverStateChanged {
            applyBlurState(animated: false)
        }
        didConfigure = true
    }

    private func setCardHovered(_ hovering: Bool) {
        guard isCardHovered != hovering else { return }
        isCardHovered = hovering
        applyBlurState(animated: true)
    }

    private func updateBackingScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        layer?.contentsScale = scale
        sharpLayer.contentsScale = scale
        blurredLayer.contentsScale = scale
        logoShadowLayer.contentsScale = scale
        logoIconLayer.contentsScale = scale
    }

    private func layoutSublayers() {
        let b = bounds
        guard !b.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let qrRect = b.insetBy(dx: 6, dy: 6)
        sharpLayer.frame = qrRect
        blurredLayer.frame = qrRect

        logoShadowLayer.isHidden = !hasLogo
        if hasLogo {
            let badgeSize = round(qrSize * 0.28)
            let iconRatio: CGFloat = (logoKind == .clashMi) ? 0.86 : 0.82
            let iconSize = round(badgeSize * iconRatio)
            let badgeOrigin = CGPoint(
                x: round((b.width - badgeSize) * 0.5),
                y: round((b.height - badgeSize) * 0.5)
            )
            logoShadowLayer.frame = CGRect(origin: badgeOrigin, size: CGSize(width: badgeSize, height: badgeSize))
            logoShadowLayer.shadowPath = CGPath(
                roundedRect: CGRect(origin: .zero, size: CGSize(width: badgeSize, height: badgeSize)),
                cornerWidth: 6,
                cornerHeight: 6,
                transform: nil
            )
            let iconOrigin = CGPoint(
                x: round((badgeSize - iconSize) * 0.5),
                y: round((badgeSize - iconSize) * 0.5)
            )
            logoIconLayer.frame = CGRect(origin: iconOrigin, size: CGSize(width: iconSize, height: iconSize))
        }
    }

    private func applyBlurState(animated: Bool) {
        let shouldBlur = !alwaysVisible && !isCardHovered && !isQrHovered
        let targetOpacity: Float = shouldBlur ? 1.0 : 0.0
        if !animated {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            blurredLayer.removeAnimation(forKey: "qrFade")
            blurredLayer.opacity = targetOpacity
            CATransaction.commit()
            return
        }
        guard blurredLayer.opacity != targetOpacity else { return }
        let currentOpacity = blurredLayer.presentation()?.opacity ?? blurredLayer.opacity
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = currentOpacity
        anim.toValue = targetOpacity
        anim.duration = 0.12
        anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        blurredLayer.opacity = targetOpacity
        CATransaction.commit()
        blurredLayer.add(anim, forKey: "qrFade")
    }
}

private struct QRCodeLayerRepresentable: NSViewRepresentable {
    let payloadKey: String
    let pair: QRCodeImageView.CachedQRPair
    let logo: CGImage?
    let logoKind: QRLogoKind
    let qrSize: CGFloat
    let alwaysVisible: Bool
    let hoverController: QRCardHoverController?

    func makeNSView(context: Context) -> QRCodeLayerNSView {
        let view = QRCodeLayerNSView(frame: NSRect(x: 0, y: 0, width: qrSize + 12, height: qrSize + 12))
        view.configure(
            payloadKey: payloadKey,
            pair: pair,
            logo: logo,
            logoKind: logoKind,
            qrSize: qrSize,
            alwaysVisible: alwaysVisible,
            hoverController: hoverController
        )
        return view
    }

    func updateNSView(_ nsView: QRCodeLayerNSView, context: Context) {
        nsView.configure(
            payloadKey: payloadKey,
            pair: pair,
            logo: logo,
            logoKind: logoKind,
            qrSize: qrSize,
            alwaysVisible: alwaysVisible,
            hoverController: hoverController
        )
    }
}


// MARK: - 9. Client Setup & Device Pairing (Per-Profile: RabbitHole, Clash Mi, sing-box & Routers)
private struct QRHoverSectionCard<Content: View>: View {
    @State private var hoverController = QRCardHoverController()
    @ViewBuilder let content: (QRCardHoverController) -> Content

    var body: some View {
        content(hoverController)
            .contentShape(Rectangle())
            .onHover { hovering in
                hoverController.setCardHovered(hovering)
            }
            .onDisappear {
                hoverController.forceBlurAndClearPointer()
            }
    }
}



struct ClientPairingCardView<TrailingButtons: View, FooterRows: View>: View {
    let model: AppState
    let profileTitle: String
    @Binding var targetIOS: Bool
    let iosLabel: String
    let desktopLabel: String
    let hasRemoteProfile: Bool
    let deepLink: String?
    let httpsUrl: String
    let qrPayload: String
    let logoKind: QRLogoKind
    let alwaysShowQrCodes: Bool
    let descriptionText: String
    let httpsButtonTitle: String
    let httpsButtonHelp: String
    let httpsCopiedToast: String
    let deepLinkButtonHelp: String
    let deepLinkCopiedToast: String
    let unavailableTitle: String
    let unavailableSubtitle: String
    @ViewBuilder let extraButtons: () -> TrailingButtons
    @ViewBuilder let footerRows: () -> FooterRows

    @ViewBuilder
    private func copyBadgeLabel(_ title: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 11, weight: .medium))
            Text(title)
        }
    }

    var body: some View {
        QRHoverSectionCard { hoverCtrl in
            VStack(alignment: .leading, spacing: 0) {
                if hasRemoteProfile, let link = deepLink, !httpsUrl.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .center, spacing: 12) {
                            Text(profileTitle)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Picker("", selection: $targetIOS) {
                                Text(iosLabel).tag(true)
                                Text(desktopLabel).tag(false)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .controlSize(.small)
                            .fixedSize()
                        }

                        HStack(alignment: .center, spacing: 16) {
                            QRCodeImageView(
                                payload: qrPayload,
                                size: 164,
                                logoKind: logoKind,
                                alwaysVisible: alwaysShowQrCodes,
                                hoverController: hoverCtrl
                            )
                            VStack(alignment: .leading, spacing: 10) {
                                Text(descriptionText)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)

                                HStack(spacing: 8) {
                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(httpsUrl, forType: .string)
                                        model.showToast(httpsCopiedToast)
                                    } label: {
                                        copyBadgeLabel(httpsButtonTitle)
                                    }
                                    .buttonStyle(.bordered)
                                    .fixedSize()
                                    .help(httpsButtonHelp)

                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(link, forType: .string)
                                        model.showToast(deepLinkCopiedToast)
                                    } label: {
                                        copyBadgeLabel(model.tr("Ссылка", "Link"))
                                    }
                                    .buttonStyle(.bordered)
                                    .fixedSize()
                                    .help(deepLinkButtonHelp)

                                    extraButtons()
                                }
                                .padding(.top, 2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.vertical, 4)
                } else {
                    CardRow {
                        StatusRowLabel(
                            title: unavailableTitle,
                            subtitle: unavailableSubtitle
                        )
                    }
                }

                Divider()
                    .opacity(0.45)
                    .padding(.vertical, 10)

                footerRows()
            }
        }
    }
}

struct SetupAndUpdatesView: View {
    @ObservedObject var model: AppState
    @ObservedObject var store: ConfigStore
    @ObservedObject var vps: VPSMonitor
    @ObservedObject var holder: MainNavHolder
    @State private var rabbitHoleTargetIOS: Bool = true
    @State private var clashMiTargetIOS: Bool = true
    @State private var singBoxTargetIOS: Bool = true

    private var selectedProfile: RoutingProfile {
        store.config.selectedProfile
    }

    private var effectiveMode: RoutingMode {
        store.config.effectiveRoutingMode(for: selectedProfile.routingMode, profileId: selectedProfile.id)
    }

    private func rotateSelectedProfileToken() {
        let prof = selectedProfile
        let ok = confirmDialog(
            title: model.tr("Перевыпустить ссылку для «\(prof.name)»?", "Rotate Subscription Link for «\(prof.name)»?"),
            message: model.tr(
                "Старый секретный токен профиля будет немедленно отозван на VPS, а телефоны и ТВ нужно будет переподключить по новому QR/URL.",
                "The previous secret profile token will be revoked on your VPS immediately; phones and TVs will need the new QR/URL."
            ),
            confirmTitle: model.tr("Перевыпустить", "Rotate Link"),
            cancelTitle: model.tr("Отмена", "Cancel"),
            destructive: true
        )
        guard ok else { return }
        let oldToken = prof.remoteSubToken
        _ = store.rotateProfileSubToken(id: prof.id)
        vps.pushSubgenStateToVPS(configStore: store, appState: model) { pushed in
            if pushed {
                vps.deleteStaleProfileTokens([oldToken], configStore: store) {
                    model.showToast(model.tr("Токен профиля перевыпущен и синхронизирован", "Profile token rotated & synced"))
                }
            } else {
                model.showToast(model.tr("Токен обновлён локально, но не удалось синхронизировать с VPS", "Token rotated locally, but failed to sync to VPS"))
            }
        }
    }

    @ViewBuilder
    private func vpsSyncAndRotateButtons() -> some View {
        let busy = vps.isSyncingRemoteSub || vps.isSyncingKeys || vps.isUpdatingStack || model.isEngineLocked
        Button(model.tr("На VPS ↻", "Sync VPS")) {
            vps.pushSubgenStateToVPS(configStore: store, appState: model) { ok in
                model.showToast(
                    ok
                        ? model.tr("Профили синхронизированы на VPS", "Profiles synced to VPS")
                        : model.tr("Не удалось синхронизировать профиль на VPS", "Failed to sync profile to VPS")
                )
            }
        }
        .buttonStyle(.bordered)
        .disabled(busy)
        .fixedSize()
        .help(model.tr("Принудительно пересобрать профиль на VPS по SSH прямо сейчас", "Push & rebuild profile on VPS via SSH immediately"))

        Button(model.tr("Перевыпустить", "Rotate")) {
            rotateSelectedProfileToken()
        }
        .buttonStyle(.bordered)
        .disabled(busy)
        .fixedSize()
        .help(model.tr("Отозвать текущий токен профиля на VPS и сгенерировать новый", "Revoke current profile token on VPS and rotate link"))
    }

    var body: some View {
        let prof = selectedProfile
        let hasRemoteProfile = (effectiveMode.usesVps || store.config.hasValidVpnUrlFormat(for: prof.id))
            && store.config.hasConfiguredVps
            && store.config.selfSniEnabled
            && !VPSMonitor.isForeignOrMissingSni(store.config.effectiveServerName, serverIp: store.config.serverIp)
        let rawSingBoxHttps = store.config.remoteSingBoxUrl(for: prof.id).trimmingCharacters(in: .whitespacesAndNewlines)
        let rawSingBoxIosHttps = store.config.remoteSingBoxIosUrl(for: prof.id).trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedSingBoxHttps = (singBoxTargetIOS && !rawSingBoxIosHttps.isEmpty) ? rawSingBoxIosHttps : rawSingBoxHttps
        let rawMihomoHttps = store.config.remoteMihomoUrl(for: prof.id).trimmingCharacters(in: .whitespacesAndNewlines)
        let rawMihomoIosHttps = store.config.remoteMihomoIosUrl(for: prof.id).trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedRabbitHoleHttps = rabbitHoleTargetIOS ? rawMihomoIosHttps : rawMihomoHttps
        let selectedClashMiHttps = clashMiTargetIOS ? rawMihomoIosHttps : rawMihomoHttps
        let singBoxDeep = store.remoteSingBoxImportDeepLink(for: prof.id, ios: singBoxTargetIOS)
        let clashMiDeep = store.clashMiRemoteImportDeepLink(for: prof.id, ios: clashMiTargetIOS)
        let rabbitHoleDeep = store.rabbitHoleRemoteImportDeepLink(for: prof.id, ios: rabbitHoleTargetIOS)
        let subgenNote: String = {
            if let h = vps.currentHealth(for: store.config),
               let subTs = h.subgenUpdatedAt, subTs > 0 {
                return model.tr(
                    " Последняя сборка на VPS: \(VPSMonitor.formatTimestamp(TimeInterval(subTs))).",
                    " Last built on VPS: \(VPSMonitor.formatTimestamp(TimeInterval(subTs)))."
                )
            }
            return ""
        }()
        let qrUnavailableTitle = model.tr("Автообновляемый QR-профиль недоступен в этом режиме", "Auto-Updating VPS QR Unavailable Here")

        Form {
            // Section 1: RabbitHole (Recommended — native zero-setup Mihomo 1.19+ on iOS, Android, macOS)
            Section {
                ClientPairingCardView(
                    model: model,
                    profileTitle: model.tr("Профиль RabbitHole · «\(prof.name)»", "RabbitHole Profile · “\(prof.name)”"),
                    targetIOS: $rabbitHoleTargetIOS,
                    iosLabel: "iPhone / iPad (iOS)",
                    desktopLabel: "Android / macOS",
                    hasRemoteProfile: hasRemoteProfile,
                    deepLink: rabbitHoleDeep,
                    httpsUrl: selectedRabbitHoleHttps,
                    qrPayload: selectedRabbitHoleHttps,
                    logoKind: .rabbitHole,
                    alwaysShowQrCodes: store.config.alwaysShowQrCodes,
                    descriptionText: model.tr(
                        "Настоящее ядро Mihomo 1.19+ без сложных настроек: просто отсканируй QR в RabbitHole — корректно держит LTE ↔ Wi‑Fi и 25-секундный 3-ярусный авто-фоллбек (Быстрый EU → Резерв → БС). Совет по приложению: в Настройках RabbitHole переключи «Пинг» с Gstatic на «Apple», а «Автопереключение» оставь Выкл и «Маршрутизация» → По умолчанию.",
                        "Runs native Mihomo 1.19+ zero-setup: scan the QR inside RabbitHole for smooth LTE ↔ Wi‑Fi handovers and 25s 3-tier auto-fallback (Fast EU → Reserve → БС). App tip: in RabbitHole Settings switch Ping from Gstatic to Apple, and leave Auto-switch = OFF and Routing = Default."
                    ) + subgenNote,
                    httpsButtonTitle: "HTTPS YAML",
                    httpsButtonHelp: model.tr(
                        rabbitHoleTargetIOS ? "Скопировать HTTPS YAML для iPhone/iPad (mihomo-ios.yaml)" : "Скопировать HTTPS YAML для Android/macOS (mihomo.yaml)",
                        rabbitHoleTargetIOS ? "Copy HTTPS YAML URL for iPhone/iPad (mihomo-ios.yaml)" : "Copy HTTPS YAML URL for Android/macOS (mihomo.yaml)"
                    ),
                    httpsCopiedToast: model.tr("HTTPS YAML URL скопирован", "HTTPS YAML URL copied"),
                    deepLinkButtonHelp: model.tr("Скопировать кликабельную deep-link ссылку rabbithole://add/...", "Copy clickable rabbithole://add/... import link"),
                    deepLinkCopiedToast: model.tr("Ссылка RabbitHole скопирована", "RabbitHole link copied"),
                    unavailableTitle: qrUnavailableTitle,
                    unavailableSubtitle: !store.config.hasConfiguredVps
                        ? model.tr("Профиль «\(prof.name)» работает в режиме без личного VPS — экспортируй автономный файл .yaml ниже или архив Clash Mi (.zip). Для полных баз RU/BY/AZ лучше выбрать .zip, а .yaml подтянет category-ru/geoip с GitHub + встроенные списки.", "Profile “\(prof.name)” runs without a personal VPS — export standalone .yaml below or the Clash Mi (.zip) archive. Use .zip for full local RU/BY/AZ lists; standalone .yaml fetches category-ru/geoip from GitHub + built-in baselines.")
                        : model.tr("Для автообновляемого QR-профиля включи собственный домен Self-SNI во вкладке «VPS». Ниже доступен офлайн-экспорт .yaml.", "Enable your custom Self-SNI domain in the VPS tab to unlock HTTPS QR auto-updates. Offline .yaml export works below.")
                ) {
                    vpsSyncAndRotateButtons()
                } footerRows: {
                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Автономный профиль Mihomo (.yaml)", "Standalone Mihomo Profile (.yaml)"),
                            subtitle: model.tr(
                                "Самодостаточный YAML профиля «\(prof.name)» для RabbitHole (без VPS), OpenWrt (nikki / OpenClash / ShellCrash), Keenetic (Entware mihomo), Asuswrt-Merlin / Padavan, Everywhere Proxy и FlClashX.",
                                "Self-contained YAML of “\(prof.name)” for RabbitHole (no VPS needed), OpenWrt (nikki / OpenClash / ShellCrash), Keenetic (Entware mihomo), Asuswrt-Merlin / Padavan, Everywhere Proxy, and FlClashX."
                            )
                        )
                    } trailing: {
                        HStack(spacing: 8) {
                            Button(model.tr("Инструкция", "Guide")) {
                                holder.openDocs(pageId: "03-mobile.md", anchor: .rabbitHoleSetup)
                            }
                            .buttonStyle(.bordered)
                            .fixedSize()
                            .help(model.tr("Открыть инструкцию и ссылки загрузки RabbitHole и роутеров", "Open guide & download links for RabbitHole and routers"))

                            Menu {
                                Button {
                                    store.exportYamlWithSavePanel(appState: model, profileId: prof.id, ios: true)
                                } label: {
                                    Label(model.tr("iPhone / iPad (iOS · mips)", "iPhone / iPad (iOS · mips)"), systemImage: "iphone")
                                }
                                Button {
                                    store.exportYamlWithSavePanel(appState: model, profileId: prof.id, ios: false)
                                } label: {
                                    Label(model.tr("Android / Роутеры / ПК (gvisor)", "Android / Routers / Desktop (gvisor)"), systemImage: "wifi.router")
                                }
                            } label: {
                                Label("\u{00A0}" + model.tr("Экспорт .yaml", "Export .yaml"), systemImage: "square.and.arrow.up")
                            }
                            .fixedSize()
                            .help(model.tr("Сохранить самодостаточный YAML для RabbitHole, роутеров или FlClashX", "Export standalone YAML for RabbitHole, routers, or FlClashX"))
                        }
                    }
                }
            } header: {
                HStack(spacing: 8) {
                    SectionHeaderText("RabbitHole · iOS · Android · macOS")
                    Text(model.tr("Рекомендуется", "Recommended"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color(nsColor: .tertiarySystemFill))
                        )
                }
            }

            // Section 2: Clash Mi (Open-source cross-platform UI + Mihomo, offline .zip backup)
            Section {
                ClientPairingCardView(
                    model: model,
                    profileTitle: model.tr("Профиль Clash Mi · «\(prof.name)»", "Clash Mi Profile · “\(prof.name)”"),
                    targetIOS: $clashMiTargetIOS,
                    iosLabel: "iPhone / iPad (iOS)",
                    desktopLabel: model.tr("Android / TV / ПК", "Android / TV / Desktop"),
                    hasRemoteProfile: hasRemoteProfile,
                    deepLink: clashMiDeep,
                    httpsUrl: selectedClashMiHttps,
                    qrPayload: selectedClashMiHttps,
                    logoKind: .clashMi,
                    alwaysShowQrCodes: store.config.alwaysShowQrCodes,
                    descriptionText: model.tr(
                        "Бесплатный кроссплатформенный клиент с открытым UI на ядре Mihomo (iOS, Android, ТВ, Windows, Linux): удобно переносить полным офлайн-архивом .zip даже без личного VPS. Для QR-ссылки обязательно примени 3 настройки ниже.",
                        "Free cross-platform open-source UI client on Mihomo (iOS, Android, TV, Windows, Linux): easy standalone .zip backup without a personal VPS. For HTTPS QR import, apply the 3 settings below."
                    ),
                    httpsButtonTitle: "HTTPS YAML",
                    httpsButtonHelp: model.tr(
                        clashMiTargetIOS ? "Скопировать HTTPS YAML для iPhone/iPad (mihomo-ios.yaml)" : "Скопировать HTTPS YAML для Android/TV/ПК (mihomo.yaml)",
                        clashMiTargetIOS ? "Copy HTTPS YAML URL for iPhone/iPad (mihomo-ios.yaml)" : "Copy HTTPS YAML URL for Android/TV/Desktop (mihomo.yaml)"
                    ),
                    httpsCopiedToast: model.tr("HTTPS YAML URL скопирован", "HTTPS YAML URL copied"),
                    deepLinkButtonHelp: model.tr("Скопировать кликабельную deep-link ссылку clashmi:// (для браузера/Заметок/ПК, не для вставки в поле URL)", "Copy clickable clashmi:// deep-link (for browser/Notes/desktop, not for pasting into Add Profile Link)"),
                    deepLinkCopiedToast: model.tr("Ссылка Clash Mi скопирована", "Clash Mi link copied"),
                    unavailableTitle: qrUnavailableTitle,
                    unavailableSubtitle: !store.config.hasConfiguredVps
                        ? model.tr("Профиль «\(prof.name)» работает в режиме без личного VPS — используй готовый офлайн-архив .zip ниже (он вшивает полные базы RU/BY/AZ с Mac прямо внутрь).", "Profile “\(prof.name)” runs without a personal VPS — use the offline .zip backup below (it bundles full Mac-compiled RU/BY/AZ lists inside).")
                        : model.tr("Для автообновляемого QR-профиля включи собственный домен Self-SNI во вкладке «VPS». Ниже доступен офлайн-архив.", "Enable your custom Self-SNI domain in the VPS tab to unlock HTTPS QR auto-updates. Offline archive export works below.")
                ) {
                    Button(model.tr("Инструкция", "Guide")) {
                        holder.openDocs(pageId: "03-mobile.md", anchor: .clashMiSetup)
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help(model.tr("Открыть инструкцию и ссылки загрузки Clash Mi", "Open Clash Mi guide & download links"))
                } footerRows: {
                    CardRow {
                        StatusRowLabel(
                            title: model.tr(
                                clashMiTargetIOS
                                    ? "Обязательные настройки Clash Mi (iPhone / iPad)"
                                    : "Рекомендуемые настройки Clash Mi (Android / TV / ПК)",
                                clashMiTargetIOS
                                    ? "Required Clash Mi Settings (iPhone / iPad)"
                                    : "Recommended Clash Mi Settings (Android / TV / Desktop)"
                            ),
                            subtitle: clashMiTargetIOS
                                ? model.tr(
                                    "1. Core Settings → Overwrite: выбери Built-in - No Overwrite (и в карточке профиля Core Overwrite → Default/No Overwrite). При Built-in Overwrite Clash Mi затирает наш DoH/DNS и ставит Fake-IP 172.19.0.1/16, что при исключении локальной сети ломает весь трафик.\n2. Core Settings → TUN: Overwrite = ВКЛ, Network stack → mips, MTU → 1280, включи excludeLocalNetworks, excludeDeviceCommunication, excludeCellularServices и excludeAPNs (чтобы Wi‑Fi, AirDrop и Push работали при активном VPN).\n3. Core Settings → DNS → Overwrite = ВЫКЛ; App Settings → Delay Test URL → http://captive.apple.com/hotspot-detect.html.\nПодсказка: импорт свежего .zip-архива ниже выставляет все 3 пункта автоматически.",
                                    "1. Core Settings → Overwrite: select Built-in - No Overwrite (and Core Overwrite → Default/No Overwrite on the profile). Built-in Overwrite replaces our DNS/DoH and changes Fake-IP to 172.19.0.1/16, breaking traffic.\n2. Core Settings → TUN: Overwrite = ON, Network stack → mips, MTU → 1280, enable excludeLocalNetworks, excludeDeviceCommunication, excludeCellularServices, and excludeAPNs (keeps Wi‑Fi, AirDrop, and Push working).\n3. Core Settings → DNS → Overwrite = OFF; App Settings → Delay Test URL → http://captive.apple.com/hotspot-detect.html.\nTip: Importing the fresh .zip backup below configures all 3 items automatically."
                                )
                                : model.tr(
                                    "1. Core Settings → Overwrite: выбери Built-in - No Overwrite (и Core Overwrite → Built-in - No Overwrite в профиле).\n2. Core Settings → DNS: выключи Overwrite (чтобы работали DoH и Real-IP из конфига).\n3. Core Settings → TUN: выбери Network stack → gvisor, MTU → 1400 и отключи оптимизацию батареи Android для Clash Mi; App Settings → Delay Test URL → http://captive.apple.com/hotspot-detect.html.",
                                    "1. Core Settings → Overwrite: select Built-in - No Overwrite (and Core Overwrite → Built-in - No Overwrite on the profile).\n2. Core Settings → DNS: turn Overwrite OFF (keeps DoH and Real-IP from config).\n3. Core Settings → TUN: set Network stack → gvisor, MTU → 1400, disable Android battery optimization; App Settings → Delay Test URL → http://captive.apple.com/hotspot-detect.html."
                                )
                        )
                    }

                    Divider()
                        .opacity(0.45)
                        .padding(.vertical, 10)

                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Архив профиля · Clash Mi (.zip)", "Profile Archive · Clash Mi (.zip)"),
                            subtitle: model.tr(
                                "Офлайн-архив Clash Mi с параметрами TUN, DoH, Fake-IP и полными .mrs/.yaml базами RU/BY/AZ из «\(prof.name)» (работает без интернета до VPS).",
                                "Standalone Clash Mi backup archive bundling TUN, DoH, Fake-IP, and full .mrs/.yaml RU/BY/AZ lists from “\(prof.name)” (works without VPS access)."
                            )
                        )
                    } trailing: {
                        HStack(spacing: 8) {
                            if !hasRemoteProfile || selectedClashMiHttps.isEmpty {
                                Button(model.tr("Инструкция", "Guide")) {
                                    holder.openDocs(pageId: "03-mobile.md", anchor: .clashMiSetup)
                                }
                                .buttonStyle(.bordered)
                                .fixedSize()
                                .help(model.tr("Открыть инструкцию и ссылки загрузки Clash Mi", "Open Clash Mi guide & download links"))
                            }

                            Menu {
                                Button {
                                    store.exportClashMiBackupZip(appState: model, profileId: prof.id, ios: true)
                                } label: {
                                    Label(model.tr("iPhone / iPad (iOS · mips)", "iPhone / iPad (iOS · mips)"), systemImage: "iphone")
                                }
                                Button {
                                    store.exportClashMiBackupZip(appState: model, profileId: prof.id, ios: false)
                                } label: {
                                    Label(model.tr("Android / TV (gvisor)", "Android / TV (gvisor)"), systemImage: "tv")
                                }
                            } label: {
                                Label("\u{00A0}" + model.tr("Экспорт .zip", "Export .zip"), systemImage: "square.and.arrow.up")
                            }
                            .fixedSize()
                            .help(model.tr("Сохранить резервный архив для Clash Mi (.zip) для iPhone/iPad или Android/TV", "Export Clash Mi backup archive (.zip) for iOS or Android/TV"))
                        }
                    }
                }
            } header: {
                SectionHeaderText("Clash Mi · iOS · Android · TV · Windows · Linux")
            }

            // Section 3: sing-box (Official SagerNet — Apple TV, Android TV/packages, OpenWrt/Keenetic & Open-Source Backup)
            Section {
                ClientPairingCardView(
                    model: model,
                    profileTitle: model.tr("Профиль sing-box · «\(prof.name)»", "sing-box Profile · “\(prof.name)”"),
                    targetIOS: $singBoxTargetIOS,
                    iosLabel: "iOS / Apple TV",
                    desktopLabel: model.tr("Android / TV / Роутеры", "Android / TV / Routers"),
                    hasRemoteProfile: hasRemoteProfile,
                    deepLink: singBoxDeep,
                    httpsUrl: selectedSingBoxHttps,
                    qrPayload: singBoxDeep ?? "",
                    logoKind: .singBox,
                    alwaysShowQrCodes: store.config.alwaysShowQrCodes,
                    descriptionText: model.tr(
                        "Официальный open-source клиент SagerNet: основной выбор для Apple TV (Import from Nearby Device), Android / TV (маршрутизация игр и TorrServe по package_name в APK с GitHub) и роутеров OpenWrt / Keenetic (HomeProxy / podkop), а также чистый запасной вариант на iPhone (узлы БС в 1 тап).",
                        "Official open-source SagerNet client: primary for Apple TV (Import from Nearby Device), Android / TV (per-app game & TorrServe routing via GitHub APK), and OpenWrt / Keenetic routers (HomeProxy / podkop), plus an ultra-clean iPhone backup (1-tap БС)."
                    ) + subgenNote,
                    httpsButtonTitle: "HTTPS JSON",
                    httpsButtonHelp: model.tr(
                        singBoxTargetIOS ? "Скопировать прямой HTTPS JSON для iPhone/iPad/Apple TV (sing-box-ios.json)" : "Скопировать прямой HTTPS JSON для Android/TV/роутеров (sing-box.json)",
                        singBoxTargetIOS ? "Copy direct HTTPS JSON for iOS/tvOS (sing-box-ios.json)" : "Copy direct HTTPS JSON for Android/TV/routers (sing-box.json)"
                    ),
                    httpsCopiedToast: model.tr("HTTPS URL для sing-box скопирован", "sing-box HTTPS URL copied"),
                    deepLinkButtonHelp: model.tr("Скопировать deep-link для импорта профиля в sing-box", "Copy sing-box:// remote profile import link"),
                    deepLinkCopiedToast: model.tr("Ссылка импорта sing-box скопирована", "sing-box import link copied"),
                    unavailableTitle: qrUnavailableTitle,
                    unavailableSubtitle: !store.config.hasConfiguredVps
                        ? model.tr("Профиль «\(prof.name)» работает в режиме без личного VPS — используй самодостаточный офлайн-файл .json ниже (category-ru и geoip качаются с GitHub через VPN Авто + встроенные списки).", "Profile “\(prof.name)” runs without a personal VPS — use the standalone offline .json below (category-ru/geoip fetch from GitHub via VPN Auto + built-in baselines).")
                        : model.tr("Для автообновляемого QR-профиля включи собственный домен Self-SNI во вкладке «VPS». Ниже доступен офлайн-экспорт.", "Enable your custom Self-SNI domain in the VPS tab to unlock HTTPS QR auto-updates. Offline export works below.")
                ) {
                    vpsSyncAndRotateButtons()
                } footerRows: {
                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Офлайн-конфиг · sing-box и роутеры (.json)", "Offline Config · sing-box & Routers (.json)"),
                            subtitle: model.tr(
                                "Самодостаточный JSON профиля «\(prof.name)» для телефонов, Apple TV, Android TV и роутеров OpenWrt / Keenetic (работает и без личного VPS).",
                                "Self-contained JSON of “\(prof.name)” for phones, Apple TV, Android TV, and OpenWrt / Keenetic routers (works even without a personal VPS)."
                            )
                        )
                    } trailing: {
                        HStack(spacing: 8) {
                            Button(model.tr("Ссылки и гайд", "Downloads & Guide")) {
                                holder.openDocs(pageId: "03-mobile.md", anchor: .singBoxSetup)
                            }
                            .buttonStyle(.bordered)
                            .fixedSize()
                            .help(model.tr("Открыть инструкцию и официальные ссылки загрузки sing-box", "Open setup guide and official sing-box download links"))

                            Menu {
                                Button {
                                    store.exportMobileSingBoxProfile(appState: model, profileId: prof.id, ios: true)
                                } label: {
                                    Label(model.tr("iPhone / iPad / Apple TV (iOS · SFI)", "iPhone / iPad / Apple TV (iOS · SFI)"), systemImage: "iphone")
                                }
                                Button {
                                    store.exportMobileSingBoxProfile(appState: model, profileId: prof.id, ios: false)
                                } label: {
                                    Label(model.tr("Android / TV / Роутеры (gvisor)", "Android / TV / Routers (gvisor)"), systemImage: "tv")
                                }
                            } label: {
                                Label("\u{00A0}" + model.tr("Экспорт .json", "Export .json"), systemImage: "square.and.arrow.up")
                            }
                            .fixedSize()
                            .help(model.tr("Сохранить офлайн-конфиг sing-box (.json) для iOS/tvOS (SFI) или Android/TV/роутеров", "Export standalone sing-box config (.json) for iOS/tvOS (SFI) or Android/TV/routers"))
                        }
                    }
                }
            } header: {
                SectionHeaderText(model.tr("sing-box · iOS · Android · Apple TV · Android TV · Роутеры", "sing-box · iOS · Android · Apple TV · Android TV · Routers"))
            }

            // Section 4: Recommended Clients by Platform & Phone Call / Background Settings
            Section {
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Какой клиент поставить и где скачать", "Which Client to Choose & Downloads"),
                        subtitle: model.tr(
                            "• iPhone / iPad: RabbitHole (основной — без настроек, авто-БС 25 с) · sing-box MT (запасной open-source, 1-тап БС) · Clash Mi (офлайн .zip без VPS).\n• Android (смартфоны и планшеты): RabbitHole или Clash Mi (авто-БС 25 с) · sing-box SFA (APK с GitHub — для игр/торрентов по package_name и жёсткого Always-on Kill Switch).\n• Apple TV: sing-box MT (удобный Import from Nearby Device с iPhone).\n• Android TV / Google TV: sing-box SFA (APK с GitHub) или Clash Mi.\n• Роутеры и ПК: OpenWrt (nikki / OpenClash / HomeProxy / podkop), Keenetic (mihomo / sing-box); Windows / Linux / 2-й Mac — Clash Mi, RabbitHole (macOS), FlClashX.",
                            "• iPhone / iPad: RabbitHole (primary — zero setup, 25s auto-БС) · sing-box MT (open-source backup, 1-tap БС) · Clash Mi (offline .zip without VPS).\n• Android (phones & tablets): RabbitHole or Clash Mi (25s auto-БС) · sing-box SFA (GitHub APK — per-app games/TorrServe & strict Always-on Kill Switch).\n• Apple TV: sing-box MT (seamless Import from Nearby Device from iPhone).\n• Android TV / Google TV: sing-box SFA (GitHub APK) or Clash Mi.\n• Routers & Desktop: OpenWrt (nikki / OpenClash / HomeProxy / podkop), Keenetic (mihomo / sing-box); Windows / Linux / 2nd Mac — Clash Mi, RabbitHole (macOS), FlClashX."
                        )
                    )
                } trailing: {
                    Button(model.tr("Ссылки загрузки", "Download Links")) {
                        holder.openDocs(pageId: "03-mobile.md", anchor: .clientDownloads)
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help(model.tr("Открыть проверенные ссылки App Store, Google Play и GitHub", "Open verified App Store, Google Play & GitHub links"))
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Звонки в WhatsApp и Telegram", "WhatsApp & Telegram Calls"),
                        subtitle: model.tr(
                            "• WhatsApp (телефон и Mac): Настройки → Конфиденциальность → Расширенные → «Защитить IP-адрес во время звонков» (ВКЛ).\n• Telegram (iPhone / Android / Mac): Настройки → Конфиденциальность → Звонки → Peer-to-Peer → «Никто», встроенный «Прокси» выключен (на iOS также разреши «Локальная сеть»; если в мобильной версии внизу «Данные и память» есть «Меньше трафика для звонков» — поставь «Никогда»).\n• Рабочие звонки (Slack Huddles, Google Meet, Zoom, Teams, Webex, Figma Audio, Miro): доски и интерфейс остаются на IP твоего VPS в «Мире», а медиа-UDP звонков идёт по 1-хопу «Звонки Авто» (в sing-box MT/Android при наличии БС-узлов — селектор «Звонки (БС)»).",
                            "• WhatsApp (mobile & Mac): Settings → Privacy → Advanced → “Protect IP address in calls” (ON).\n• Telegram (iPhone / Android / Mac): Settings → Privacy & Security → Calls → Peer-to-Peer → “Nobody” and built-in Proxy OFF (on iOS also allow Local Network; if your mobile version shows “Use Less Data for Calls” under Data & Storage, set it to “Never”)."
                            + "\n• Work calls (Slack Huddles, Google Meet, Zoom, Teams, Webex, Figma Audio, Miro): boards and workspaces stay on your VPS IP in World, while WebRTC media UDP uses 1-hop “Calls Auto” (in sing-box MT/Android, selector “Calls (WL)” appears when БС nodes are available)."
                        )
                    )
                } trailing: {
                    Button(model.tr("Инструкция", "Guide")) {
                        holder.openDocs(pageId: "03-mobile.md", anchor: .mobileCalls)
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help(model.tr("Открыть раздел по звонкам в Telegram, WhatsApp и мессенджерах", "Open calls setup guide for Telegram, WhatsApp & messengers"))
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Фон и стабильность на iOS и Android", "iOS & Android Background Stability"),
                        subtitle: model.tr(
                            "iOS: Настройки → VPN → (i) → «Подключение по запросу» (Connect on Demand). Android: Батарея → «Без ограничений» для VPN-клиента, WhatsApp и Telegram; Частный DNS → «Отключено» или «Авто».",
                            "iOS: Settings → VPN → (i) → “Connect on Demand”. Android: Battery → “Unrestricted” for the VPN client, WhatsApp, and Telegram; Private DNS → “Off” or “Auto”."
                        )
                    )
                } trailing: {
                    Button(model.tr("Инструкция", "Guide")) {
                        holder.openDocs(pageId: "03-mobile.md", anchor: .mobileBackground)
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help(model.tr("Открыть раздел по фоновой работе и стабильности Wi‑Fi ↔ LTE", "Open background stability & Wi‑Fi ↔ cellular handover guide"))
                }
            } header: {
                SectionHeaderText(model.tr("Какой клиент выбрать · звонки и фон", "Recommended Clients · Calls & Background"))
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}


// MARK: - 10. Full-Window Native Onboarding & Quick Setup Overlay
struct OnboardingWelcomeOverlay: View {
    @ObservedObject var model: AppState
    @ObservedObject var store: ConfigStore
    @ObservedObject var vps: VPSMonitor
    @ObservedObject var runner: InAppTaskRunner

    @State private var step: Int
    @State private var initialSuggestedName: String = ""
    @State private var profileNameDraft: String = ""
    @State private var vpnUrlDraft: String = ""
    @State private var sshHostDraft: String = ""
    @State private var sshKeyDraft: String = ""
    @State private var sniDomainDraft: String = ""
    @State private var vpsInspection: VPSInspectionState = .unchecked
    @State private var pythonReady: Bool = hasUsablePython3()

    init(
        model: AppState,
        store: ConfigStore,
        vps: VPSMonitor,
        runner: InAppTaskRunner,
        initialStep: Int = 0
    ) {
        self.model = model
        self.store = store
        self.vps = vps
        self.runner = runner
        _step = State(initialValue: initialStep)
    }

    private static let blueAppIcon: NSImage = {
        if let url = Bundle.main.url(forResource: "off", withExtension: "icns"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return makeShytokrytoAppIcon()
    }()

    private var trimmedVpnDraft: String {
        vpnUrlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isVpnDraftVerified: Bool {
        !trimmedVpnDraft.isEmpty && trimmedVpnDraft == model.verifiedVpnSubUrl && model.subTestOk != false
    }

    private var hasReadyVpn: Bool {
        isVpnDraftVerified || ShytokrytoConfig.isValidHttpUrl(trimmedVpnDraft)
    }

    private var isVpsHealthy: Bool {
        if case .healthy = vpsInspection { return true }
        return false
    }

    private var hasReadyVps: Bool {
        isVpsHealthy || (store.config.hasConfiguredVps && vpsInspection == .unchecked)
    }

    private var readySummaryText: String {
        if hasReadyVpn && hasReadyVps {
            return model.tr("Готов двойной режим · Подписка VPN + твой VPS", "Dual Mode Ready · VPN Subscription + Personal VPS")
        }
        if hasReadyVps {
            return model.tr("Готов режим · Только твой VPS", "VPS Only Mode Ready · Personal VPS")
        }
        if hasReadyVpn {
            return model.tr("Готов режим · Только подписка VPN (без VPS)", "VPN Only Mode Ready (No VPS Required)")
        }
        return model.tr("Проверь подписку или сервер — либо открой приложение и настрой позже", "Verify a subscription or server — or open the app and configure later")
    }

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()

            if step == 0 {
                welcomeStepView
            } else {
                quickSetupStepView
            }
        }
        .navigationTitle(step == 1 ? model.tr("Настройка подключения", "Connection Setup") : "")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                HeaderLanguageMenu(model: model)
            }
        }
        .onChange(of: model.lang) { _, newLang in
            if !initialSuggestedName.isEmpty && profileNameDraft == initialSuggestedName {
                let nextSug = store.suggestShortProfileName(lang: newLang)
                initialSuggestedName = nextSug
                profileNameDraft = nextSug
            }
        }
        .onAppear {
            let isFresh = !store.config.hasConfiguredVps
                && !store.config.hasValidVpnUrlFormat
                && store.config.profiles.count == 1
                && store.config.profiles[0].name == "Основной"
                && store.config.autoGenerateProfileName
            if isFresh {
                let suggested = store.suggestShortProfileName(lang: model.lang)
                initialSuggestedName = suggested
                profileNameDraft = suggested
            } else {
                profileNameDraft = store.config.selectedProfile.name
            }
            vpnUrlDraft = store.config.subscriptions.first(where: { $0.enabled })?.url ?? store.config.vpnSubUrl
            sshHostDraft = store.config.sshTarget
            sshKeyDraft = store.config.sshKeyPath
            if !VPSMonitor.isForeignOrMissingSni(store.config.serverName, serverIp: store.config.serverIp) {
                sniDomainDraft = store.config.serverName
            }
            vpsInspection = .unchecked
            pythonReady = hasUsablePython3()
            model.refreshNotificationAuthStatus()
            model.launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            pythonReady = hasUsablePython3()
        }
    }

    private var welcomeStepView: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 12)

            Image(nsImage: Self.blueAppIcon)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 138, height: 138)

            VStack(spacing: 8) {
                Text("shytokryto")
                    .font(.system(size: 27, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(.primary)

                Text(model.tr(
                    "Персональная маршрутизация без всплывающих окон, со строгим Kill Switch и постоянным выходным IP.",
                    "Headless personal routing with zero popup windows, Strict Lockdown Kill Switch, and a dedicated exit IP."
                ))
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .frame(maxWidth: 480)
            }

            VStack(alignment: .leading, spacing: 0) {
                welcomeFeatureRow(
                    icon: "point.3.connected.trianglepath.dotted",
                    title: model.tr("Мультипрофили, мультиподписки и личный VPS", "Multi-Profiles, Multi-Subscriptions & Personal VPS"),
                    sub: model.tr("Одновременные направления РФ, РБ и АЗ с запретом DIRECT и постоянным чистым IP твоего VPS.", "Simultaneous RU, BY, and AZ split directions with DIRECT locks and your dedicated VPS IP.")
                )
                Divider()
                    .opacity(0.55)
                    .padding(.leading, 48)
                welcomeFeatureRow(
                    icon: "shield.lefthalf.filled",
                    title: model.tr("Системный туннель, строгий Kill Switch и DoH DNS", "Headless Tunnel, Strict Kill Switch & DoH DNS"),
                    sub: model.tr("Переключается в один клик без запросов пароля и полностью блокирует утечки при обрыве или выключении VPN.", "Toggles passwordlessly and locks down all external leaks on tunnel drops or VPN off.")
                )
                Divider()
                    .opacity(0.55)
                    .padding(.leading, 48)
                welcomeFeatureRow(
                    icon: "iphone.gen3",
                    title: model.tr("Профили для RabbitHole, Clash Mi, sing-box и роутеров", "Profiles for RabbitHole, Clash Mi, sing-box & Routers"),
                    sub: model.tr("Подключение по QR-коду, deep-link или готовыми файлами (.json, .zip, .yaml) для всех устройств.", "Pair via QR code, deep-links, or standalone exports (.json, .zip, .yaml) across all devices.")
                )
            }
            .frame(maxWidth: 548, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .quaternarySystemFill))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.6)
            )

            VStack(spacing: 14) {
                HStack(spacing: 14) {
                    Button {
                        let imported = store.importFullSystemBackup(appState: model) {
                            askOptionalBackupPassword(lang: model.lang, forImport: true)
                        }
                        if imported {
                            model.authLock.setProtectionEnabled(store.config.requireBiometricAuth)
                            model.completeOnboarding()
                        }
                    } label: {
                        Text(model.tr("Восстановить из бэкапа", "Restore from Backup"))
                            .lineLimit(1)
                            .frame(minWidth: 220, maxWidth: 220, minHeight: 24)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)

                    Button {
                        step = 1
                    } label: {
                        Text(model.tr("Начать настройку", "Set Up Connection"))
                            .lineLimit(1)
                            .frame(minWidth: 220, maxWidth: 220, minHeight: 24)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }

                Button {
                    model.completeOnboarding(openSettingsIfUnconfigured: true)
                } label: {
                    Text(model.tr("Пропустить · настроить позже", "Skip · Configure Later"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)

            Spacer(minLength: 16)
        }
        .padding(.horizontal, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func welcomeFeatureRow(icon: String, title: String, sub: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Text(sub)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var vpsStatusDisplay: (icon: String?, color: Color, text: String) {
        if vps.isProvisioningVPS {
            return (nil, .secondary, vps.statusNote)
        }
        switch vpsInspection {
        case .unchecked:
            if store.config.hasConfiguredVps {
                let cc = store.config.vpsCountryCode.isEmpty ? "DE" : store.config.vpsCountryCode.uppercased()
                let label = store.config.serverName.isEmpty ? store.config.serverIp : store.config.serverName
                return (
                    "checkmark.circle.fill",
                    StatusPalette.green,
                    model.tr(
                        "Сохранён сервер (\(cc) · \(label)) · нажми «Проверить сервер» для живой диагностики служб по SSH.",
                        "Saved server (\(cc) · \(label)) · click Check Server to verify live services over SSH."
                    )
                )
            }
            return (
                nil,
                .secondary,
                model.tr(
                    "Введи SSH-адрес и нажми «Проверить сервер»: мы проверим, установлен ли стек и работают ли службы.",
                    "Enter SSH host and click Check Server: we will inspect whether the stack is installed and healthy."
                )
            )
        case .checking:
            return (
                nil,
                .secondary,
                model.tr("Подключаюсь по SSH и проверяю службы сервера…", "Connecting over SSH & inspecting server services…")
            )
        case .healthy(let msg):
            return ("checkmark.circle.fill", StatusPalette.green, msg)
        case .needsRepair(let msg):
            return ("exclamationmark.triangle.fill", StatusPalette.amber, msg)
        case .cleanServer(let msg):
            let hasErr = !(vps.lastError ?? "").isEmpty
            return (hasErr ? "exclamationmark.triangle.fill" : "info.circle.fill", hasErr ? StatusPalette.red : .secondary, msg)
        case .unreachable(let msg):
            return ("xmark.circle.fill", StatusPalette.red, msg)
        }
    }

    private var quickSetupStepView: some View {
        Form {
            Section {
                Text(model.tr(
                    "Укажи подписку VPN, подключи свой VPS по SSH — или заполни оба блока для двойного режима.",
                    "Add a VPN subscription URL, inspect your personal VPS over SSH, or configure both for Dual Mode."
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .listRowInsets(EdgeInsets(top: 0, leading: 2, bottom: 2, trailing: 2))
                .listRowBackground(Color.clear)
            }

            // Block 1: macOS System Permissions & Launch at Login
            Section {
                    if !pythonReady {
                        CardRow {
                            StatusRowLabel(
                                title: "Python 3.9+ (Apple CLT / Homebrew)",
                                subtitle: model.tr(
                                    "Нужен рабочий Python 3.9+ для генерации конфигов, маршрутов и CLI (в чистой macOS /usr/bin/python3 — заглушка).",
                                    "Working Python 3.9+ is required for config generation, routing, and CLI (/usr/bin/python3 is an uninitialized shim on fresh macOS)."
                                ),
                                statusIcon: "exclamationmark.triangle.fill",
                                statusIconColor: StatusPalette.amber
                            )
                        } trailing: {
                            Button(model.tr("Установить", "Install")) {
                                DispatchQueue.global(qos: .userInitiated).async {
                                    _ = runExec("/usr/bin/xcode-select", ["--install"], timeout: 10)
                                }
                                model.showToast(model.tr(
                                    "Открыто окно Apple Command Line Tools — нажми «Установить».",
                                    "Apple Command Line Tools prompt opened — click Install."
                                ))
                            }
                            .buttonStyle(.borderedProminent)
                            .fixedSize()
                        }
                    }
                    let daemonsReady = model.coreDaemonInstalled && model.wdInstalled && !model.wdLegacy
                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Системные службы (туннель, Kill Switch и DNS)", "System Daemons (Tunnel, Kill Switch & DNS)"),
                            subtitle: daemonsReady
                                ? model.tr(
                                    "Установлены · переключение VPN, Kill Switch и сброс DNS работают без пароля.",
                                    "Installed · VPN, Kill Switch, and DNS flush run passwordlessly."
                                )
                                : (!model.clashInstalled
                                    ? model.tr(
                                        "Основное ядро mihomo ещё не установлено — установи его в 1 клик (работает и без Homebrew), затем подключи системные службы.",
                                        "Primary engine mihomo is not installed yet — install it in 1 click (works with or without Homebrew), then install system daemons."
                                    )
                                    : model.tr(
                                        "Запрашивает Touch ID / пароль один раз — дальше туннель, Kill Switch и сброс DNS работают без пароля.",
                                        "Requests Touch ID / password once — tunnel, Kill Switch, and DNS flush run passwordlessly afterward."
                                    )),
                            statusIcon: daemonsReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                            statusIconColor: daemonsReady ? StatusPalette.green : StatusPalette.amber
                        )
                    } trailing: {
                        if daemonsReady {
                            Text(model.tr("Готово", "Ready"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else if !model.clashInstalled {
                            Button(model.tr("Установить mihomo", "Install mihomo")) {
                                model.updateDependencyInApp("mihomo", openSettings: false)
                            }
                            .buttonStyle(.borderedProminent)
                            .fixedSize()
                            .disabled(runner.isRunning || model.isEngineLocked || model.isBusy("dep_update"))
                        } else {
                            Button(model.tr("Установить службы", "Install Daemons")) {
                                model.installSystemDaemonsInApp(startAfterInstall: false)
                            }
                            .buttonStyle(.borderedProminent)
                            .fixedSize()
                            .disabled(runner.isRunning || model.isEngineLocked)
                        }
                    }

                    let notifDenied = model.notificationAuthStatus == .denied
                    let notifGranted = model.notificationAuthStatus == .authorized || model.notificationAuthStatus == .provisional
                    let notifOn = notifGranted && model.desktopNotificationLevel != .off
                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Уведомления macOS", "macOS Notifications"),
                            subtitle: notifOn
                                ? model.tr(
                                    "Разрешены · \(model.desktopNotificationLevel.title(.ru))",
                                    "Allowed · \(model.desktopNotificationLevel.title(.en))"
                                )
                                : (notifDenied
                                    ? model.tr(
                                        "Отклонены в macOS — открой Системные настройки → Уведомления.",
                                        "Denied in macOS — open System Settings → Notifications."
                                    )
                                    : model.tr(
                                        "Баннеры о сбоях, авторезерве, Kill Switch, гостевом Wi‑Fi и обновлениях.",
                                        "Banners for errors, failover, Kill Switch, Captive Wi‑Fi, and updates."
                                    )),
                            statusIcon: notifOn ? "checkmark.circle.fill" : (notifDenied ? "exclamationmark.triangle.fill" : nil),
                            statusIconColor: notifOn ? StatusPalette.green : (notifDenied ? StatusPalette.amber : nil)
                        )
                    } trailing: {
                        if notifDenied {
                            Button(model.tr("Настройки…", "Settings…")) {
                                model.openNotificationSystemSettings()
                            }
                            .buttonStyle(.bordered)
                            .fixedSize()
                        } else if model.notificationAuthStatus == .notDetermined {
                            Button(model.tr("Разрешить", "Allow")) {
                                model.setDesktopNotificationLevel(.important)
                            }
                            .buttonStyle(.bordered)
                            .fixedSize()
                        } else {
                            NativeTahoeSwitch(
                                isOn: Binding(
                                    get: { model.desktopNotificationLevel != .off },
                                    set: { model.setDesktopNotificationLevel($0 ? .important : .off) }
                                )
                            )
                        }
                    }

                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Автозапуск при входе в macOS", "Launch at macOS Login"),
                            subtitle: model.tr(
                                "Автоматически поднимает тихую иконку в строке меню после входа в систему.",
                                "Automatically starts the silent menu-bar controller after login."
                            ),
                            statusIcon: model.launchAtLoginEnabled ? "checkmark.circle.fill" : nil,
                            statusIconColor: model.launchAtLoginEnabled ? StatusPalette.green : nil
                        )
                    } trailing: {
                        NativeTahoeSwitch(
                            isOn: Binding(
                                get: { model.launchAtLoginEnabled },
                                set: { model.setLaunchAtLogin($0) }
                            )
                        )
                    }

                    if model.luluInstalled {
                        let luluReady = model.luluExtActive && !model.luluPaused
                        CardRow {
                            StatusRowLabel(
                                title: "LuLu Firewall",
                                subtitle: luluReady
                                    ? model.tr(
                                        "Активен · разреши запросы для mihomo / sing-box / shytokryto",
                                        "Active · allow network prompts for mihomo / sing-box / shytokryto"
                                    )
                                    : model.tr(
                                        "Установлен, но сетевое расширение не активно или на паузе",
                                        "Installed, but the network extension is inactive or paused"
                                    ),
                                statusIcon: luluReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                                statusIconColor: luluReady ? StatusPalette.green : StatusPalette.amber
                            )
                        } trailing: {
                            if luluReady {
                                Text(model.tr("Активен", "Active"))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            } else {
                                Button(model.tr("Открыть LuLu", "Open LuLu")) {
                                    if let p = model.detectLuluAppPathSync() {
                                        NSWorkspace.shared.open(URL(fileURLWithPath: p))
                                    }
                                }
                                .buttonStyle(.bordered)
                                .fixedSize()
                            }
                        }
                    }

                    if model.onboardingMissingPermissionCount >= 2 {
                        CardRow {
                            StatusRowLabel(
                                title: model.tr("Запросить все недостающие разрешения", "Request All Pending Permissions"),
                                subtitle: model.tr(
                                    "Запросит выбранные разрешения и автозапуск последовательно за один шаг.",
                                    "Request pending permissions and launch at login sequentially in one step."
                                )
                            )
                        } trailing: {
                            Button(model.tr("Разрешить всё", "Allow All")) {
                                model.requestAllOnboardingPermissions()
                            }
                            .buttonStyle(.borderedProminent)
                            .fixedSize()
                            .disabled(runner.isRunning || model.isEngineLocked)
                        }
                    }
                } header: {
                    HStack(spacing: 5) {
                        SectionHeaderText(model.tr("1. Системные разрешения и автозапуск", "1. macOS Permissions & Startup"))
                        PeelInfoButton(
                            title: model.tr("Какие разрешения требуются macOS", "How macOS Permissions Work"),
                            message: model.tr(
                                "Системные службы (туннель, Kill Switch и сброс DNS), уведомления macOS и автозапуск настраиваются заранее здесь. Сетевое расширение LuLu (если установлено) по правилам macOS одобряется отдельно в Системных настройках, а Touch ID во вкладке «Доступ» защищает ключи на 30 минут.",
                                "System daemons (tunnel, Kill Switch, and passwordless DNS flush), macOS notifications, and Launch at Login are configured upfront here. By macOS security rules, the LuLu Network Extension (if installed) is approved separately in System Settings, while Touch ID in Access protects secrets per 30-minute session."
                            )
                        )
                    }
                }

                // Block 2: First Profile, VPN Subscription & Directions
                Section {
                    CardRow {
                        Text(model.tr("Название первого профиля", "First Profile Name"))
                    } trailing: {
                        TextField("", text: $profileNameDraft, prompt: Text(store.suggestShortProfileName(lang: model.lang)))
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                            .frame(minWidth: 160, maxWidth: 240)
                    }

                    CardRow {
                        VStack(alignment: .leading, spacing: 4) {
                            TextField(
                                "",
                                text: $vpnUrlDraft,
                                prompt: Text(model.tr("URL подписки VPN · https://sub.example.com/... (YAML, JSON или URI)", "VPN Subscription URL · https://sub.example.com/... (YAML, JSON, or URI list)"))
                            )
                            .textFieldStyle(.plain)
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .onChange(of: vpnUrlDraft) { _, _ in
                                model.subTestOk = nil
                                model.subTestWarn = false
                                model.subTestStatus = ""
                            }

                            if store.config.subscriptions.count > 1 {
                                Text(model.tr(
                                    "Всего подписок: \(store.config.subscriptions.count) · управление всеми подписками — во вкладке «Подписки VPN».",
                                    "Total subscriptions: \(store.config.subscriptions.count) · manage all providers under VPN Subscriptions."
                                ))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }

                    let dirOptions: [(code: String, label: String)] = [
                        ("RU", model.tr("Россия", "Russia")),
                        ("BY", model.tr("Беларусь", "Belarus")),
                        ("AZ", model.tr("Азербайджан", "Azerbaijan")),
                    ]
                    let selProf = store.config.selectedProfile
                    ForEach(dirOptions, id: \.code) { item in
                        let isDirOn = selProf.isDirectionEnabled(item.code)
                        let forbidDirect = selProf.isDirectForbidden(for: item.code)
                        CardRow {
                            HStack(spacing: 10) {
                                FlagpackIconView(code: item.code)
                                    .frame(width: 20)
                                StatusRowLabel(
                                    title: model.tr("Направление · \(item.label) (\(item.code))", "Direction · \(item.label) (\(item.code))"),
                                    subtitle: isDirOn
                                        ? (forbidDirect
                                            ? model.tr("Выделена отдельная сплит-категория с защитой Запретить DIRECT", "Dedicated split route with Forbid DIRECT lock")
                                            : model.tr("Выделена отдельная сплит-категория (DIRECT разрешён)", "Dedicated split route (DIRECT allowed)"))
                                        : model.tr("Отключено — сайты этой страны идут через «Мир»", "Off — uses global World route")
                                )
                            }
                        } trailing: {
                            NativeTahoeSwitch(
                                isOn: Binding(
                                    get: { store.config.selectedProfile.isDirectionEnabled(item.code) },
                                    set: { on in
                                        let idx = store.config.selectedProfileIndex
                                        var dirs = Set(store.config.profiles[idx].normalizedDirections)
                                        if on { dirs.insert(item.code) } else { dirs.remove(item.code) }
                                        store.config.profiles[idx].enabledDirections = ["RU", "BY", "AZ"].filter { dirs.contains($0) }
                                        store.save()
                                        if !trimmedVpnDraft.isEmpty && isVpnDraftVerified {
                                            model.testSubscriptionUrl(trimmedVpnDraft, saveOnSuccess: true)
                                        }
                                    }
                                )
                            )
                        }
                    }

                    CardRow {
                        let subDisplay: (icon: String?, color: Color, text: String) = {
                            if model.subTestRunning {
                                return (nil, .secondary, model.subTestStatus)
                            }
                            if let ok = model.subTestOk {
                                if !ok {
                                    return ("xmark.circle.fill", StatusPalette.red, model.subTestStatus)
                                }
                                if model.subTestWarn {
                                    return ("exclamationmark.triangle.fill", StatusPalette.amber, model.subTestStatus)
                                }
                                return ("checkmark.circle.fill", StatusPalette.green, model.subTestStatus)
                            }
                            if isVpnDraftVerified {
                                return (
                                    "checkmark.circle.fill",
                                    StatusPalette.green,
                                    model.tr("Подписка проверена и активна", "Subscription verified and ready")
                                )
                            }
                            if !trimmedVpnDraft.isEmpty {
                                return (
                                    "info.circle.fill",
                                    .secondary,
                                    model.tr("Ссылка не проверена · нажми «Проверить подписку»", "URL not verified yet · click Verify Subscription")
                                )
                            }
                            return (
                                nil,
                                .secondary,
                                model.tr("Необязательно, если у тебя есть свой VPS (или используй одну подписку вообще без VPS).", "Optional if you have your own VPS (or use a subscription alone without any VPS).")
                            )
                        }()

                        HStack(spacing: 6) {
                            if model.subTestRunning {
                                SmallSpinnerView()
                            } else if let ic = subDisplay.icon {
                                Image(systemName: ic)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(subDisplay.color)
                            }
                            Text(subDisplay.text)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } trailing: {
                        Button(model.tr("Проверить подписку", "Verify Subscription")) {
                            model.testSubscriptionUrl(trimmedVpnDraft, saveOnSuccess: true)
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.subTestRunning || trimmedVpnDraft.isEmpty)
                    }
                } header: {
                    HStack(spacing: 5) {
                        SectionHeaderText(model.tr("2. Подписка коммерческого VPN", "2. Commercial VPN Subscription"))
                        PeelInfoButton(
                            title: model.tr("Какие подписки поддерживаются", "Supported Subscriptions"),
                            message: model.tr(
                                "Поддерживаются Clash/Mihomo YAML, sing-box JSON, Xray и списки URI (12 протоколов: VLESS/XHTTP, Trojan, Hysteria2, TUIC, Shadowsocks, VMess, AnyTLS, WireGuard/AmneziaWG, SOCKS5, HTTP(S), ShadowTLS и Mieru). Позже в разделе «Подписки VPN» можно добавить несколько провайдеров одновременно.",
                                "Supports Clash/Mihomo YAML, sing-box JSON, Xray, and URI lists (12 protocols: VLESS/XHTTP, Trojan, Hysteria2, TUIC, Shadowsocks, VMess, AnyTLS, WireGuard/AmneziaWG, SOCKS5, HTTP(S), ShadowTLS, and Mieru). Add multiple providers later under VPN Subscriptions."
                            )
                        )
                    }
                }

                // Block 3: Personal VPS over SSH + Optional Self-SNI
                Section {
                    CardRow {
                        TextField(
                            "",
                            text: $sshHostDraft,
                            prompt: Text(model.tr("SSH-адрес сервера · например root@203.0.113.10 или алиас из ~/.ssh/config", "Server SSH host · e.g. root@203.0.113.10 or ~/.ssh/config alias"))
                        )
                        .textFieldStyle(.plain)
                        .lineLimit(1)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onChange(of: sshHostDraft) { _, _ in
                            vpsInspection = .unchecked
                        }
                    }

                    let obSshAuth = VPSMonitor.describeEffectiveSshAuth(
                        sshTarget: sshHostDraft,
                        explicitKeyPath: sshKeyDraft,
                        lang: model.lang
                    )
                    CardRow {
                        TextField(
                            "",
                            text: $sshKeyDraft,
                            prompt: Text(model.tr(
                                "Путь к локальному SSH-ключу · \(obSshAuth.promptPlaceholder)",
                                "Local SSH key path · \(obSshAuth.promptPlaceholder)"
                            ))
                        )
                        .textFieldStyle(.plain)
                        .lineLimit(1)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onChange(of: sshKeyDraft) { _, _ in
                            vpsInspection = .unchecked
                        }
                    }

                    CardRow {
                        VStack(alignment: .leading, spacing: 5) {
                            TextField(
                                "",
                                text: $sniDomainDraft,
                                prompt: Text(model.tr("Свой домен Self-SNI (опционально) · например edge.example.com", "Custom Self-SNI domain (optional) · e.g. edge.example.com"))
                            )
                            .textFieldStyle(.plain)
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .onChange(of: sniDomainDraft) { _, _ in
                                vps.dnsCheckOk = nil
                                vps.dnsCheckMessage = ""
                                vpsInspection = .unchecked
                            }

                            Text(model.tr(
                                "Если домена пока нет — оставь поле пустым: временно подставится www.microsoft.com (Vision заработает сразу, но без своего домена недоступны Hysteria2 и QR-автообновление).",
                                "If you don't have a domain yet, leave empty to use www.microsoft.com temporarily (Hysteria2 & HTTPS QR auto-updates require your own domain)."
                            ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    } trailing: {
                        PeelInfoButton(
                            title: model.tr("Как настроить домен Self-SNI", "How to Set Up Self-SNI Domain"),
                            message: model.tr(
                                "1. Направь A-запись домена (например edge.example.com) на IPv4 твоего VPS.\n2. В Cloudflare обязательно оставь серое облако (DNS Only).\n\nСвой домен открывает Let's Encrypt, Hysteria2 UDP и автообновляемые профили устройств.",
                                "1. Point an A record (e.g. edge.example.com) to your VPS IPv4.\n2. Keep Cloudflare in DNS Only (gray cloud).\n\nA custom Self-SNI enables Let's Encrypt, Hysteria2 backup, and HTTPS device profiles."
                            )
                        )
                    }

                    if !vps.dnsCheckMessage.isEmpty {
                        CardRow {
                            HStack(spacing: 6) {
                                if vps.isCheckingDns {
                                    SmallSpinnerView()
                                } else if let dok = vps.dnsCheckOk {
                                    Image(systemName: dok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(dok ? StatusPalette.green : StatusPalette.amber)
                                }
                                Text(vps.dnsCheckMessage)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    let vStatus = vpsStatusDisplay
                    CardRow {
                        HStack(spacing: 6) {
                            if vps.isSyncingKeys || vps.isProvisioningVPS || vpsInspection == .checking {
                                SmallSpinnerView()
                            } else if let ic = vStatus.icon {
                                Image(systemName: ic)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(vStatus.color)
                            }
                            Text(vStatus.text)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } trailing: {
                        HStack(spacing: 8) {
                            if !sniDomainDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Button("DNS") {
                                    let parsed = VPSMonitor.splitSshTargetAndPort(sshHostDraft).hostTarget
                                    let hostIp = parsed.contains("@")
                                        ? String(parsed.split(separator: "@").last ?? "")
                                        : (parsed.isEmpty ? store.config.serverIp : parsed)
                                    let cleanIp = hostIp.range(of: #"^\d{1,3}(\.\d{1,3}){3}$"#, options: .regularExpression) != nil ? hostIp : store.config.serverIp
                                    vps.verifyCustomSniDns(domain: sniDomainDraft, expectedServerIp: cleanIp, lang: model.lang)
                                }
                                .disabled(vps.isCheckingDns || vps.isProvisioningVPS || vps.isSyncingKeys)
                            }

                            Button(model.tr("Проверить сервер", "Check Server")) {
                                store.config.sshTarget = sshHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                store.config.sshKeyPath = VPSMonitor.normalizePortableSshKeyPath(sshKeyDraft)
                                store.save()
                                vpsInspection = .checking
                                vps.inspectVpsForSetup(
                                    customDomain: sniDomainDraft,
                                    configStore: store,
                                    appState: model
                                ) { result in
                                    vpsInspection = result
                                }
                            }
                            .disabled(vps.isSyncingKeys || vps.isProvisioningVPS || sshHostDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            if case .needsRepair = vpsInspection {
                                Button(model.tr("Починить сервер", "Repair Server")) {
                                    store.config.sshTarget = sshHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                    store.config.sshKeyPath = VPSMonitor.normalizePortableSshKeyPath(sshKeyDraft)
                                    store.save()
                                    vps.provisionOrUpdateDomainOnVPS(
                                        customDomain: sniDomainDraft,
                                        configStore: store,
                                        appState: model
                                    ) { ok, msg in
                                        vpsInspection = ok ? .healthy(msg) : .needsRepair(msg)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(vps.isSyncingKeys || vps.isProvisioningVPS)
                            } else if case .cleanServer = vpsInspection {
                                Button(model.tr("Развернуть с нуля", "Install Stack")) {
                                    store.config.sshTarget = sshHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                    store.config.sshKeyPath = VPSMonitor.normalizePortableSshKeyPath(sshKeyDraft)
                                    store.save()
                                    vps.provisionOrUpdateDomainOnVPS(
                                        customDomain: sniDomainDraft,
                                        configStore: store,
                                        appState: model
                                    ) { ok, msg in
                                        vpsInspection = ok ? .healthy(msg) : .cleanServer(msg)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(vps.isSyncingKeys || vps.isProvisioningVPS)
                            }
                        }
                    }
                } header: {
                    HStack(spacing: 5) {
                        SectionHeaderText(model.tr("3. Личный сервер VPS по SSH (опционально)", "3. Personal VPS via SSH (Optional)"))
                        PeelInfoButton(
                            title: model.tr("Требования к серверу VPS", "VPS Server Requirements"),
                            message: model.tr(
                                "• Система: чистая Ubuntu 22.04+ или Debian 12+.\n• Ресурсы: от 1 vCPU, 1 ГБ ОЗУ, 10 ГБ SSD и публичный IPv4.\n• Внешние порты: 22/tcp, 80/tcp, 443/tcp, 8443/tcp и 443/udp.\n• Доступ по ключу: ssh-copy-id -i ~/.ssh/id_ed25519.pub -o IdentityAgent=none -o IdentitiesOnly=yes root@203.0.113.10",
                                "• OS: clean Ubuntu 22.04+ or Debian 12+.\n• Specs: 1+ vCPU, 1 GB RAM, 10 GB SSD, dedicated IPv4.\n• Open ports: 22/tcp, 80/tcp, 443/tcp, 8443/tcp, and 443/udp.\n• Key login: ssh-copy-id -i ~/.ssh/id_ed25519.pub -o IdentityAgent=none -o IdentitiesOnly=yes root@203.0.113.10"
                            )
                        )
                    }
                }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .softTopScrollEdgeEffect()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider().opacity(0.5)

                HStack(spacing: 12) {
                    Button {
                        step = 0
                    } label: {
                        Text(model.tr("Назад", "Back"))
                    }
                    .buttonStyle(.bordered)

                    Text(readySummaryText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer()

                    Button {
                        let cleanProfileName = profileNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleanProfileName.isEmpty && !store.config.profiles.isEmpty {
                            store.config.profiles[store.config.selectedProfileIndex].name = cleanProfileName
                        }
                        if trimmedVpnDraft.isEmpty {
                            if store.config.subscriptions.count <= 1 {
                                store.config.vpnSubUrl = ""
                                store.config.subscriptions.removeAll()
                                for idx in store.config.profiles.indices {
                                    store.config.profiles[idx].enabledSubscriptionIds.removeAll()
                                }
                            }
                        } else if isVpnDraftVerified || ShytokrytoConfig.isValidHttpUrl(trimmedVpnDraft) {
                            store.config.vpnSubUrl = trimmedVpnDraft
                            let host = URL(string: trimmedVpnDraft)?.host ?? "VPN"
                            if !store.config.subscriptions.contains(where: { $0.url == trimmedVpnDraft }) {
                                let newSub = VPNSubscriptionEntry(
                                    id: UUID(),
                                    name: ShytokrytoConfig.friendlySubName(fromHost: host),
                                    url: trimmedVpnDraft,
                                    enabled: true
                                )
                                store.config.subscriptions.append(newSub)
                                for idx in store.config.profiles.indices where !store.config.profiles[idx].enabledSubscriptionIds.isEmpty && !store.config.profiles[idx].enabledSubscriptionIds.contains(newSub.id) {
                                    store.config.profiles[idx].enabledSubscriptionIds.append(newSub.id)
                                }
                            }
                        }
                        let cleanSsh = sshHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleanSsh.isEmpty {
                            store.config.sshTarget = cleanSsh
                            store.config.sshKeyPath = VPSMonitor.normalizePortableSshKeyPath(sshKeyDraft)
                        }
                        store.save()
                        _ = store.reconcileRoutingMode()
                        let shouldApply = store.config.hasConfiguredVps || store.config.hasValidVpnUrlFormat
                        model.completeOnboarding(openSettingsIfUnconfigured: true)
                        if shouldApply {
                            let needRefreshSub = !isVpnDraftVerified && !trimmedVpnDraft.isEmpty
                            DispatchQueue.main.async {
                                model.autoApplyConfigToCore(refreshSubscription: needRefreshSub)
                            }
                        }
                    } label: {
                        Text(
                            (hasReadyVpn || hasReadyVps)
                                ? model.tr("Всё готово — вперёд!", "All Set — Let's Go!")
                                : model.tr("Открыть приложение", "Open App")
                        )
                        .padding(.horizontal, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(vps.isProvisioningVPS || model.subTestRunning)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
            }
            .background(.bar)
        }
    }
}

