import AppKit
import ImageIO
import SwiftUI

// MARK: - Accent & Liquid Glass Surface Primitives

enum GlassAccent {
    case violet, coral, amber, steel, mint

    var rim: Color {
        switch self {
        case .violet: Color(hex: 0x8B75FF, opacity: 0.36)
        case .coral: Color(hex: 0x2247E5, opacity: 0.38)
        case .amber: Color(hex: 0xFFC84D, opacity: 0.34)
        case .steel: Theme.adaptive(light: 0x2A3854, dark: 0xFFFFFF, lightOpacity: 0.18, darkOpacity: 0.18)
        case .mint: Color(hex: 0x38D9C0, opacity: 0.38)
        }
    }

    /// Bright cursor-tracked specular rim highlight color.
    var rimSpotlight: Color {
        switch self {
        case .violet: Color(hex: 0xA896FF, opacity: 0.85)
        case .coral: Color(hex: 0x60A5FA, opacity: 0.88)
        case .amber: Color(hex: 0xFDE047, opacity: 0.85)
        case .steel: Color(hex: 0xB8DCFF, opacity: 0.75)
        case .mint: Color(hex: 0x6EE7B7, opacity: 0.85)
        }
    }

    var rimSpotlightRGBA: SpotlightRGBA {
        switch self {
        case .violet: SpotlightRGBA(hex: 0xA896FF, alpha: 0.85)
        case .coral: SpotlightRGBA(hex: 0x60A5FA, alpha: 0.88)
        case .amber: SpotlightRGBA(hex: 0xFDE047, alpha: 0.85)
        case .steel: SpotlightRGBA(hex: 0xB8DCFF, alpha: 0.75)
        case .mint: SpotlightRGBA(hex: 0x6EE7B7, alpha: 0.85)
        }
    }

    /// Soft cursor-tracked surface spotlight color.
    var surfaceSpotlight: Color {
        switch self {
        case .violet: Color(hex: 0x7A5CFF, opacity: 0.16)
        case .coral: Color(hex: 0x2247E5, opacity: 0.16)
        case .amber: Color(hex: 0xF59E0B, opacity: 0.15)
        case .steel: Color(hex: 0x9EC4F2, opacity: 0.13)
        case .mint: Color(hex: 0x38D9C0, opacity: 0.15)
        }
    }

    var surfaceSpotlightRGBA: SpotlightRGBA {
        switch self {
        case .violet: SpotlightRGBA(hex: 0x7A5CFF, alpha: 0.16)
        case .coral: SpotlightRGBA(hex: 0x2247E5, alpha: 0.16)
        case .amber: SpotlightRGBA(hex: 0xF59E0B, alpha: 0.15)
        case .steel: SpotlightRGBA(hex: 0x9EC4F2, alpha: 0.13)
        case .mint: SpotlightRGBA(hex: 0x38D9C0, alpha: 0.15)
        }
    }

    var rimRGBA: SpotlightRGBA {
        switch self {
        case .violet: SpotlightRGBA(hex: 0x8B75FF, alpha: 0.36)
        case .coral: SpotlightRGBA(hex: 0x2247E5, alpha: 0.38)
        case .amber: SpotlightRGBA(hex: 0xFFC84D, alpha: 0.34)
        case .steel: SpotlightRGBA(hex: 0xB8DCFF, alpha: 0.18)
        case .mint: SpotlightRGBA(hex: 0x38D9C0, alpha: 0.38)
        }
    }

    var tintRGBA: SpotlightRGBA {
        switch self {
        case .violet: SpotlightRGBA(hex: 0x4622BC, alpha: 0.12)
        case .coral: SpotlightRGBA(hex: 0x2247E5, alpha: 0.10)
        case .amber: SpotlightRGBA(hex: 0xEE9A0B, alpha: 0.09)
        case .steel: SpotlightRGBA(hex: 0xB8DCFF, alpha: 0.04)
        case .mint: SpotlightRGBA(hex: 0x0D7A72, alpha: 0.10)
        }
    }

    var tint: Color {
        switch self {
        case .violet: Color(hex: 0x4622BC, opacity: 0.12)
        case .coral: Color(hex: 0x2247E5, opacity: 0.10)
        case .amber: Color(hex: 0xEE9A0B, opacity: 0.09)
        case .steel: Color(hex: 0xB8DCFF, opacity: 0.04)
        case .mint: Color(hex: 0x0D7A72, opacity: 0.10)
        }
    }

    var text: Color {
        switch self {
        case .violet: Glass.violet300
        case .coral: Glass.coral300
        case .amber: Glass.amber300
        case .steel: Glass.silver
        case .mint: Theme.mint300
        }
    }
}

// MARK: - Mouse Cursor Hover Lighting System

/// Pre-resolved sRGB color stop used for cached Core Animation radial spotlight textures.
struct SpotlightRGBA: Hashable, Sendable {
    var r: UInt8
    var g: UInt8
    var b: UInt8
    var a: UInt8

    init(hex: UInt32, alpha: Double) {
        self.r = UInt8((hex >> 16) & 0xFF)
        self.g = UInt8((hex >> 8) & 0xFF)
        self.b = UInt8(hex & 0xFF)
        self.a = UInt8((min(max(alpha, 0), 1) * 255).rounded())
    }

    init(r: Double, g: Double, b: Double, a: Double) {
        self.r = UInt8((min(max(r, 0), 1) * 255).rounded())
        self.g = UInt8((min(max(g, 0), 1) * 255).rounded())
        self.b = UInt8((min(max(b, 0), 1) * 255).rounded())
        self.a = UInt8((min(max(a, 0), 1) * 255).rounded())
    }

    func scaledAlpha(_ factor: Double) -> SpotlightRGBA {
        SpotlightRGBA(
            r: Double(r) / 255,
            g: Double(g) / 255,
            b: Double(b) / 255,
            a: (Double(a) / 255) * factor
        )
    }

    var cgColor: CGColor {
        CGColor(
            colorSpace: Self.sRGB,
            components: [CGFloat(r) / 255, CGFloat(g) / 255, CGFloat(b) / 255, CGFloat(a) / 255]
        )!
    }

    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let clear = SpotlightRGBA(r: 0, g: 0, b: 0, a: 0)
    static func white(_ alpha: Double) -> SpotlightRGBA { SpotlightRGBA(r: 1, g: 1, b: 1, a: alpha) }
}

/// Renders each unique radial gradient stop list once into a GPU-friendly CGImage and shares it
/// across every panel, card, and row in the app.
@MainActor
private enum SpotlightTextureCache {
    private static var cache: [[SpotlightRGBA]: CGImage] = [:]

    static func image(for stops: [SpotlightRGBA]) -> CGImage? {
        if let hit = cache[stops] { return hit }
        guard stops.count >= 2 else { return nil }

        // Fade to same-hue alpha 0 instead of transparent black so dark glass never gets a muddy edge.
        var clean = stops
        for i in 1..<clean.count where clean[i].a == 0 {
            let prev = clean[i - 1]
            clean[i] = SpotlightRGBA(r: Double(prev.r) / 255, g: Double(prev.g) / 255, b: Double(prev.b) / 255, a: 0)
        }

        let dim = 160
        let center = CGPoint(x: CGFloat(dim) / 2, y: CGFloat(dim) / 2)
        let radius = CGFloat(dim) / 2
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: nil, width: dim, height: dim, bitsPerComponent: 8, bytesPerRow: dim * 4,
            space: SpotlightRGBA.sRGB, bitmapInfo: bitmapInfo
        ) else { return nil }

        let cgColors = clean.map(\.cgColor) as CFArray
        let locations: [CGFloat] = clean.indices.map { CGFloat($0) / CGFloat(clean.count - 1) }
        guard let grad = CGGradient(colorsSpace: SpotlightRGBA.sRGB, colors: cgColors, locations: locations) else {
            return nil
        }

        ctx.drawRadialGradient(
            grad,
            startCenter: center, startRadius: 0,
            endCenter: center, endRadius: radius,
            options: [.drawsBeforeStartLocation]
        )
        guard let img = ctx.makeImage() else { return nil }
        cache[stops] = img
        return img
    }
}

/// Visual configuration for a Core Animation cursor-tracked spotlight layer.
struct GlassSpotlightConfig: Equatable {
    var cornerRadius: CGFloat
    var surfaceRadius: CGFloat
    var rimRadius: CGFloat
    var lineWidth: CGFloat
    var surfaceStops: [SpotlightRGBA]
    var rimStops: [SpotlightRGBA]
    var secondarySurfaceRadius: CGFloat = 0
    var secondarySurfaceStops: [SpotlightRGBA] = []
    var baseFill: SpotlightRGBA? = nil
}

/// Non-observed bridge between SwiftUI hover callbacks and a Core Animation spotlight NSView.
/// Moving the cursor updates CALayer positions directly inside a disabled-action CATransaction,
/// so continuous tracking never invalidates SwiftUI view bodies or triggers AppKit layout walks.
@MainActor
final class SpotlightController {
    fileprivate weak var view: GlassSpotlightNSView?
    private var pendingPoint: CGPoint?
    private var hideGeneration: UInt64 = 0
    private var onScrollDismiss: (() -> Void)?

    fileprivate func attach(_ view: GlassSpotlightNSView) {
        self.view = view
        if let pt = pendingPoint {
            view.setCursor(pt)
        }
    }

    func move(to point: CGPoint, onScrollDismiss: (() -> Void)? = nil) {
        hideGeneration &+= 1
        pendingPoint = point
        if let onScrollDismiss {
            self.onScrollDismiss = onScrollDismiss
        }
        let key = ObjectIdentifier(self)
        ScrollActivity.registerActiveSpotlight(key: key) { [weak self] in
            self?.dismissForScroll()
        }
        view?.setCursor(point)
    }

    func hide(afterFade: (() -> Void)? = nil) {
        pendingPoint = nil
        ScrollActivity.unregisterActiveSpotlight(key: ObjectIdentifier(self))
        view?.setCursor(nil)
        guard let afterFade else { return }
        hideGeneration &+= 1
        let gen = hideGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.hideGeneration == gen, self.pendingPoint == nil else { return }
                afterFade()
            }
        }
    }

    func hideImmediately() {
        hideGeneration &+= 1
        pendingPoint = nil
        ScrollActivity.unregisterActiveSpotlight(key: ObjectIdentifier(self))
        view?.setCursor(nil)
    }

    private func dismissForScroll() {
        let cb = onScrollDismiss
        hide {
            cb?()
        }
    }
}

/// Flipped, hit-test-transparent NSView that composites the cursor-tracked radial surface glow
/// and specular border highlight purely on CALayers.
final class GlassSpotlightNSView: NSView {
    fileprivate var appliedConfig: GlassSpotlightConfig?
    private let containerLayer = CALayer()
    private let baseFillLayer = CALayer()
    private let surfaceContainer = CALayer()
    private let surfaceSpot = CALayer()
    private let secondarySpot = CALayer()
    private let rimContainer = CALayer()
    private let rimMaskLayer = CALayer()
    private let rimSpot = CALayer()
    private var cursor: CGPoint?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        guard let root = layer else { return }

        containerLayer.opacity = 0
        containerLayer.isHidden = true
        containerLayer.isGeometryFlipped = true

        baseFillLayer.isHidden = true
        surfaceContainer.masksToBounds = true
        surfaceContainer.isGeometryFlipped = true
        secondarySpot.isHidden = true

        rimContainer.isGeometryFlipped = true
        rimMaskLayer.backgroundColor = nil
        rimMaskLayer.borderColor = SpotlightRGBA.white(1).cgColor
        rimContainer.mask = rimMaskLayer

        surfaceContainer.addSublayer(surfaceSpot)
        surfaceContainer.addSublayer(secondarySpot)
        rimContainer.addSublayer(rimSpot)

        containerLayer.addSublayer(baseFillLayer)
        containerLayer.addSublayer(surfaceContainer)
        containerLayer.addSublayer(rimContainer)
        root.addSublayer(containerLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyScale()
    }

    override func layout() {
        super.layout()
        applyFrames()
    }

    fileprivate func apply(config: GlassSpotlightConfig) {
        guard config != appliedConfig else { return }
        appliedConfig = config
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if let fill = config.baseFill {
            baseFillLayer.backgroundColor = fill.cgColor
            baseFillLayer.isHidden = false
        } else {
            baseFillLayer.isHidden = true
        }

        surfaceSpot.bounds = CGRect(x: 0, y: 0, width: config.surfaceRadius * 2, height: config.surfaceRadius * 2)
        surfaceSpot.contents = SpotlightTextureCache.image(for: config.surfaceStops)

        if config.secondarySurfaceRadius > 0 && !config.secondarySurfaceStops.isEmpty {
            secondarySpot.bounds = CGRect(x: 0, y: 0, width: config.secondarySurfaceRadius * 2, height: config.secondarySurfaceRadius * 2)
            secondarySpot.contents = SpotlightTextureCache.image(for: config.secondarySurfaceStops)
            secondarySpot.isHidden = false
        } else {
            secondarySpot.isHidden = true
        }

        rimSpot.bounds = CGRect(x: 0, y: 0, width: config.rimRadius * 2, height: config.rimRadius * 2)
        rimSpot.contents = SpotlightTextureCache.image(for: config.rimStops)
        rimMaskLayer.borderWidth = config.lineWidth

        applyFrames()
        applyScale()
        CATransaction.commit()
    }

    fileprivate func setCursor(_ point: CGPoint?) {
        if let pt = point {
            let wasHidden = cursor == nil
            cursor = pt
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            containerLayer.isHidden = false
            surfaceSpot.position = pt
            secondarySpot.position = pt
            rimSpot.position = pt
            CATransaction.commit()
            if wasHidden {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.08)
                containerLayer.opacity = 1
                CATransaction.commit()
            }
        } else {
            guard cursor != nil else { return }
            cursor = nil
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.13)
            containerLayer.opacity = 0
            CATransaction.commit()
        }
    }

    private func applyFrames() {
        let b = bounds
        let rawR = appliedConfig?.cornerRadius ?? 0
        let maxR = min(b.width, b.height) / 2
        let r = max(0, min(rawR, maxR))
        let curve: CALayerCornerCurve = (maxR > 0 && rawR >= maxR - 0.5) ? .circular : .continuous

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        containerLayer.frame = b

        baseFillLayer.frame = b
        baseFillLayer.cornerRadius = r
        baseFillLayer.cornerCurve = curve

        surfaceContainer.frame = b
        surfaceContainer.cornerRadius = r
        surfaceContainer.cornerCurve = curve

        rimContainer.frame = b
        rimMaskLayer.frame = b
        rimMaskLayer.cornerRadius = r
        rimMaskLayer.cornerCurve = curve
        CATransaction.commit()
    }

    private func applyScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contentsScale = scale
        containerLayer.contentsScale = scale
        baseFillLayer.contentsScale = scale
        surfaceContainer.contentsScale = scale
        surfaceSpot.contentsScale = scale
        secondarySpot.contentsScale = scale
        rimContainer.contentsScale = scale
        rimMaskLayer.contentsScale = scale
        rimSpot.contentsScale = scale
        CATransaction.commit()
    }
}

/// SwiftUI wrapper around `GlassSpotlightNSView`.
struct GlassSpotlightView: NSViewRepresentable {
    var controller: SpotlightController
    var config: GlassSpotlightConfig

    func makeNSView(context: Context) -> GlassSpotlightNSView {
        let view = GlassSpotlightNSView()
        view.apply(config: config)
        controller.attach(view)
        return view
    }

    func updateNSView(_ nsView: GlassSpotlightNSView, context: Context) {
        controller.attach(nsView)
        nsView.apply(config: config)
    }
}

/// Quiet editorial hover highlight (matches `styles.css`: subtle border/fill shift, no neon spotlight).
struct GlassHoverLightModifier: ViewModifier {
    var accent: GlassAccent = .violet
    var cornerRadius: CGFloat = 4
    var spotlightRadius: CGFloat = 220
    var interactive: Bool = false
    var lift: CGFloat = 0

    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if interactive && isHovered {
                    RoundedRectangle(cornerRadius: min(cornerRadius, 4), style: .continuous)
                        .strokeBorder(Theme.line2, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .onHover { h in
                guard interactive, !ScrollActivity.isScrolling else { return }
                isHovered = h
            }
    }
}

/// Editorial row hover fill (`background: var(--hover)`).
struct GlassRowHoverModifier: ViewModifier {
    var accent: GlassAccent = .violet
    var cornerRadius: CGFloat = 4
    var horizontalInset: CGFloat = -8

    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .background {
                if hovered {
                    RoundedRectangle(cornerRadius: min(cornerRadius, 4), style: .continuous)
                        .fill(Theme.hover.opacity(0.65))
                        .padding(.horizontal, horizontalInset)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onHover { h in
                guard !ScrollActivity.isScrolling else { return }
                hovered = h
            }
    }
}

extension View {
    /// VoiceOver name and hover tooltip for an icon-only control; the tooltip shows the shortcut when there is one.
    func iconLabel(_ name: String, key: String? = nil) -> some View {
        accessibilityLabel(name).help(key.map { "\(name) (\($0))" } ?? name)
    }

    /// Adds cursor-tracked radial surface + rim spotlight lighting.
    func glassHoverLight(
        accent: GlassAccent = .violet,
        cornerRadius: CGFloat = 16,
        spotlightRadius: CGFloat = 220,
        interactive: Bool = false,
        lift: CGFloat = -1.5
    ) -> some View {
        modifier(GlassHoverLightModifier(
            accent: accent,
            cornerRadius: cornerRadius,
            spotlightRadius: spotlightRadius,
            interactive: interactive,
            lift: lift
        ))
    }

    /// Adds cursor-tracked row selection lighting on hover.
    func glassRowHover(
        accent: GlassAccent = .violet,
        cornerRadius: CGFloat = 10,
        horizontalInset: CGFloat = -8
    ) -> some View {
        modifier(GlassRowHoverModifier(
            accent: accent,
            cornerRadius: cornerRadius,
            horizontalInset: horizontalInset
        ))
    }
}

extension Glass {
    static let mint = Theme.mint
    static let mint300 = Theme.mint300
    static let steel = Theme.muted
    static let line = Theme.line
    static let line2 = Theme.line2

    /// Full-window After Hours aurora: the sky wash plus indigo, cobalt and cerulean light pools
    /// that the glass panels pick their colour up from.
    struct WindowBackdrop: View {
        var body: some View {
            ZStack {
                Theme.sunset
                pool(Theme.adaptive(light: 0x8C78FF, dark: 0x4622BC, lightOpacity: 0.40, darkOpacity: 0.55), at: UnitPoint(x: 0.08, y: 0.02), radius: 720)
                pool(Theme.adaptive(light: 0x78AAFF, dark: 0x2247E5, lightOpacity: 0.50, darkOpacity: 0.42), at: UnitPoint(x: 0.95, y: 0.12), radius: 680)
                pool(Theme.adaptive(light: 0x38BDF8, dark: 0x0066BC, lightOpacity: 0.35, darkOpacity: 0.50), at: UnitPoint(x: 0.58, y: 1.08), radius: 820)
            }
            .allowsHitTesting(false)
            .ignoresSafeArea()
        }

        private func pool(_ color: Color, at center: UnitPoint, radius: CGFloat) -> some View {
            RadialGradient(colors: [color, .clear], center: center, startRadius: 0, endRadius: radius)
        }
    }
}

/// Architectural flat ruled panel (`.panel` over sunset sky wash, 4px radius, crisp 1px hairline).
struct GlassPanel<Content: View>: View {
    var accent: GlassAccent = .violet
    var padding: CGFloat = 20
    var radius: CGFloat = 4
    var interactive: Bool = false
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: min(radius, 4), style: .continuous)
                .fill(Theme.surface.opacity(hovering && interactive ? 0.62 : 0.44))
        )
        .overlay(
            RoundedRectangle(cornerRadius: min(radius, 4), style: .continuous)
                .strokeBorder(hovering && interactive ? Theme.line2 : Theme.line, lineWidth: 1)
        )
        .onHover { h in
            guard interactive, !ScrollActivity.isScrolling else { return }
            hovering = h
        }
    }
}

/// Panel header bar (`.ph`).
struct PanelHead<Trailing: View>: View {
    var title: String
    var meta: String = ""
    @ViewBuilder var trailing: Trailing

    init(_ title: String, meta: String = "", @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title; self.meta = meta; self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(title)
                .font(Theme.Fonts.medium(15))
                .foregroundStyle(Theme.slate)
            Spacer(minLength: 4)
            if !meta.isEmpty {
                Text(meta)
                    .font(Theme.Fonts.body(13))
                    .foregroundStyle(Theme.muted)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            trailing
        }
    }
}

/// Editorial KPI stat block (`.panel` with muted label, crisp 28pt tabular numeral, muted subline).
struct GlassKPI: View {
    var label: String
    var value: String
    var subtitle: String
    var accent: GlassAccent = .violet
    var valueColor: Color = Theme.slate

    var body: some View {
        GlassPanel(accent: accent, padding: 16, radius: 4) {
            VStack(alignment: .leading, spacing: 0) {
                Text(label)
                    .font(Theme.Fonts.body(13))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                Text(value)
                    .font(Theme.Fonts.medium(28))
                    .monospacedDigit()
                    .tracking(-0.6)
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .padding(.top, 6)
                    .padding(.bottom, 4)
                    .contentTransition(.numericText())
                Text(subtitle.isEmpty ? " " : subtitle)
                    .font(Theme.Fonts.body(12.5))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(2)
                    .minimumScaleFactor(0.88)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
        }
    }
}

/// Editorial status indicator / crisp flat 4px tag (`.st` language: color carries meaning).
struct GlassChip: View {
    enum Tone { case neutral, violet, coral, amber, mint }
    var text: String
    var tone: Tone = .neutral

    init(_ text: String, tone: Tone = .neutral) {
        self.text = text; self.tone = tone
    }

    private var fg: Color {
        switch tone {
        case .neutral: Theme.muted
        case .violet: Theme.music
        case .coral: Theme.audience
        case .amber: Theme.business
        case .mint: Theme.mint
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(fg).frame(width: 6, height: 6)
            Text(text)
                .font(Theme.Fonts.medium(12.5))
                .foregroundStyle(fg)
        }
        .padding(.horizontal, 7)
        .frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(fg.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(fg.opacity(0.24), lineWidth: 1))
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// A short error with the one action that fixes it, shared by every inline error.
struct ErrorFix: View {
    var message: String
    var fix: String?
    var action: () -> Void = {}

    init(_ message: String, fix: String? = nil, action: @escaping () -> Void = {}) {
        self.message = message; self.fix = fix; self.action = action
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(message).font(Theme.Fonts.body(12)).foregroundStyle(Theme.red)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 4)
            if let fix { MiniPillButton(title: fix, action: action) }
        }
    }
}

extension NSOpenPanel {
    /// Folder picker for settings rows and "Choose folder…" fixes; nil when cancelled.
    @MainActor static func folder(at path: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: path)
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

/// Editorial `.btn` / `.btn.primary`: 4px radius, flat neutral panel or full sunset gradient primary.
struct GlassOrbButton: View {
    var title: String
    var systemImage: String? = nil
    var primary: Bool = false
    var disabled: Bool = false
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12.5, weight: .medium))
                }
                Text(title)
                    .font(Theme.Fonts.medium(13.5))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(primary ? Theme.accentInk : Theme.slate)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(
                Capsule()
                    .fill(
                        primary
                            ? AnyShapeStyle(Theme.sunsetButton)
                            : AnyShapeStyle(hovering ? Theme.surface2 : Theme.surface)
                    )
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        primary ? Color.clear : (hovering ? Theme.line2 : Theme.line),
                        lineWidth: 1
                    )
            )
            .overlay { if primary { Glass.shine } }
            .shadow(color: primary ? Color(hex: 0x2D58F0, opacity: 0.35) : .clear, radius: 10, y: 4)
            .brightness(primary && hovering && !disabled ? 0.05 : 0)
            .opacity(disabled ? 0.45 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { h in
            guard !ScrollActivity.isScrolling else { return }
            hovering = h
        }
    }
}

/// Compact editorial `.btn.sm`: 4px radius, height 30, crisp hairline border.
struct MiniPillButton: View {
    var title: String
    var active: Bool = false
    var warning: Bool = false
    var disabled: Bool = false
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.Fonts.medium(12.5))
                .foregroundStyle(
                    warning ? Theme.red
                    : (active ? Theme.accentInk : Theme.slate)
                )
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(
                    Capsule().fill(
                        warning
                            ? AnyShapeStyle(Theme.red.opacity(hovering ? 0.16 : 0.08))
                            : (active
                               ? AnyShapeStyle(Theme.sunsetButton)
                               : AnyShapeStyle(hovering ? Theme.surface2 : Theme.surface))
                    )
                )
                .overlay(
                    Capsule().strokeBorder(
                        warning
                            ? Theme.red.opacity(0.6)
                            : (active ? Color.clear : (hovering ? Theme.line2 : Theme.line)),
                        lineWidth: 1
                    )
                )
                .overlay { if active { Glass.shine } }
                .brightness(active && hovering && !disabled ? 0.05 : 0)
                .opacity(disabled ? 0.45 : 1)
                .contentShape(Capsule())
                .fixedSize()
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .animation(Theme.Motion.micro, value: hovering)
        .accessibilityAddTraits(active ? .isSelected : [])
        .onHover { h in
            guard !ScrollActivity.isScrolling else { return }
            hovering = h
        }
    }
}

/// Editorial switch matching sunset accent tokens.
struct GlassSwitch: View {
    @Binding var isOn: Bool
    var onChange: ((Bool) -> Void)? = nil
    @State private var hovering = false

    var body: some View {
        Button {
            withAnimation(Theme.Motion.short) { isOn.toggle() }
            onChange?(isOn)
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isOn ? Theme.accent : Theme.track)  // Syncopate: gradient reserved for Export Reel
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isOn ? Color.clear : Theme.line2, lineWidth: 1)
                    )
                Circle()
                    .fill(isOn ? Theme.accentInk : Theme.slate)
                    .frame(width: 16, height: 16)
                    .padding(3)
            }
            .frame(width: 40, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
        .onHover { hovering = $0 }
    }
}

/// Architectural segmented control (`.seg`): 4px radius, 1px hairline dividers, active solid `--ink` fill + `--panel` text.
struct GlassSegmentBar<T: Hashable>: View {
    var options: [(T, String)]
    @Binding var selection: T
    @State private var hoveredTab: T?
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.element.0) { idx, item in
                let val = item.0
                let label = item.1
                let isOn = selection == val
                let isHov = hoveredTab == val
                Button {
                    withAnimation(Theme.Motion.micro) { selection = val }
                } label: {
                    let parts = Self.split(label)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(parts.name)
                            .font(Theme.Fonts.medium(12.5))
                        if let count = parts.count {
                            Text(count)
                                .font(Theme.Fonts.mono(11))
                                .opacity(isOn ? 0.72 : 0.65)
                        }
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(isOn || isHov ? Theme.slate : Theme.muted)
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background {
                        if isOn {
                            Glass.Lens().matchedGeometryEffect(id: "thumb", in: thumb)
                        } else if isHov {
                            Capsule().fill(Theme.hover.opacity(0.6))
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .onHover { h in
                    guard !ScrollActivity.isScrolling else { return }
                    if h { hoveredTab = val } else if hoveredTab == val { hoveredTab = nil }
                }
            }
        }
        .padding(2)
        .animation(Theme.Motion.micro, value: hoveredTab)
        .background(Capsule().fill(Theme.surface3.gradient))
        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 1))
        .accessibilityElement(children: .contain)  // callers name the group with .accessibilityLabel
    }

    private static func split(_ label: String) -> (name: String, count: String?) {
        guard label.hasSuffix(")"), let open = label.lastIndex(of: "(") else { return (label, nil) }
        let inner = label[label.index(after: open)..<label.index(before: label.endIndex)]
        guard !inner.isEmpty, inner.allSatisfy(\.isNumber) else { return (label, nil) }
        return (label[..<open].trimmingCharacters(in: .whitespaces), String(inner))
    }

}

/// Segmented 20-cell progress meter (`.cells`) or flat comparison bar (`.bar`).
struct GlassBar: View {
    enum Tone { case violet, coral, steel, amber, mint }
    var fraction: Double
    var tone: Tone = .violet
    var height: CGFloat = 8
    var fillColor: Color?
    var segmented: Bool = true
    var cells: Int = 20
    @Environment(\.colorScheme) private var colorScheme

    private var activeColor: Color {
        if let fillColor { return fillColor }
        return switch tone {
        case .violet: Theme.music
        case .coral: Theme.audience
        case .steel: Theme.faint
        case .amber: Theme.business
        case .mint: Theme.mint
        }
    }

    var body: some View {
        let clamped = min(max(fraction, 0), 1)
        let color = Theme.resolve(activeColor, for: colorScheme)
        let track = Theme.resolve(Theme.track, for: colorScheme)
        Canvas { ctx, size in
            guard size.width > 2, size.height > 1 else { return }
            if segmented {
                let count = max(4, cells)
                let gap: CGFloat = 3
                let cellW = max(2, (size.width - CGFloat(count - 1) * gap) / CGFloat(count))
                let lit = clamped > 0 ? max(1, Int((clamped * Double(count)).rounded())) : 0
                for i in 0..<count {
                    let x = CGFloat(i) * (cellW + gap)
                    let rect = CGRect(x: x, y: 0, width: cellW, height: size.height)
                    ctx.fill(Path(rect), with: .color(i < lit ? color : track))
                }
            } else {
                let trackRect = CGRect(origin: .zero, size: size)
                ctx.fill(Path(trackRect), with: .color(track))
                let fillW = size.width * clamped
                if fillW > 0.5 {
                    ctx.fill(Path(CGRect(x: 0, y: 0, width: fillW, height: size.height)), with: .color(color))
                }
            }
        }
        .frame(height: max(height, 6))
        .animation(nil, value: colorScheme)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((clamped * 100).rounded())) percent")
    }
}

/// Editorial underline tabs (`.tabs`: full-width 1px bottom rule, 2px solid accent underline on active tab).
struct EditorialTabBar<T: Hashable>: View {
    var options: [(T, String)]
    @Binding var selection: T
    var accent: Color = Theme.accent
    @State private var hovered: T?
    @Namespace private var underline

    var body: some View {
        HStack(spacing: 28) {
            ForEach(options, id: \.0) { val, label in
                let isOn = selection == val
                let isHov = hovered == val
                Button {
                    withAnimation(Theme.Motion.micro) { selection = val }
                } label: {
                    VStack(spacing: 0) {
                        Text(label)
                            .font(isOn ? Theme.Fonts.medium(15) : Theme.Fonts.body(15))
                            .fixedSize()
                            .foregroundStyle(isOn || isHov ? Theme.slate : Theme.muted)
                            .frame(height: 38)
                        Color.clear.frame(height: 3)
                            .overlay {
                                if isOn {
                                    Capsule().fill(accent).matchedGeometryEffect(id: "selection", in: underline)
                                }
                            }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .onHover { h in
                    if h { hovered = val } else if hovered == val { hovered = nil }
                }
            }
            Spacer(minLength: 0)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.line2).frame(height: 1)
        }
        .accessibilityElement(children: .contain)
    }
}


/// Editorial status indicator word (`.st`: 6px colored circle + medium label, no pill box).
struct EditorialStatusWord: View {
    var text: String
    var color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
                .font(Theme.Fonts.medium(13))
                .foregroundStyle(color)
        }
        .fixedSize()
    }
}

/// Editorial square checkbox (`.chk`: 18x18, 3px radius, accent fill when checked).
struct EditorialCheckbox: View {
    var checked: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(checked ? Theme.accent : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(checked ? Theme.accent : Theme.muted, lineWidth: 1.5)
                    )
                if checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(Theme.accentInk)
                }
            }
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 16-step beat sequencer progress meter (`.steps16` for This Week).
struct StepSequencer16: View {
    var fraction: Double
    var color: Color = Theme.accent

    var body: some View {
        let clamped = min(max(fraction, 0), 1)
        let onCount = clamped > 0 ? max(1, Int((clamped * 16.0).rounded())) : 0
        HStack(spacing: 3) {
            ForEach(0..<16, id: \.self) { i in
                Rectangle()
                    .fill(i < onCount ? color : (i % 4 == 0 ? Theme.line2 : Theme.track))
                    .frame(height: 10)
            }
        }
    }
}

/// Dot-line row meter (`.dline`: filled circles for played / completed, hollow ringed circles for never played).
struct DotRowMeter: View {
    var count: Int = 12
    var lit: Int
    var ringed: Bool = false
    var color: Color = Theme.live
    var dotSize: CGFloat = 8

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<count, id: \.self) { i in
                if i < lit {
                    if ringed {
                        Circle()
                            .strokeBorder(color, lineWidth: 1.8)
                            .frame(width: dotSize, height: dotSize)
                    } else {
                        Circle()
                            .fill(color)
                            .frame(width: dotSize, height: dotSize)
                    }
                } else {
                    Circle()
                        .fill(Theme.dotOff)
                        .frame(width: dotSize, height: dotSize)
                }
            }
        }
    }
}

/// Screen title header (`.head`: 30pt medium title, 15pt muted sub, right-aligned 4px buttons, bottom hairline).
struct GlassScreenHeader<Trailing: View>: View {
    var title: String
    var subtitle: String
    @ViewBuilder var trailing: Trailing

    init(_ title: String, subtitle: String = "", @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title; self.subtitle = subtitle; self.trailing = trailing()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(Theme.Fonts.display(30))
                        .tracking(-0.3)
                        .foregroundStyle(Theme.slate)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(Theme.Fonts.body(14.5))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 10)
                HStack(spacing: 8) { trailing }
            }
            .padding(.bottom, 16)

            Rectangle().fill(Theme.line2).frame(height: 1)
        }
        .padding(.bottom, 2)
    }
}

/// Editorial text input (`.field input`: 4px radius, height 36, `--raise` fill, `--hair` border).
struct GlassField: View {
    var label: String
    var placeholder: String = ""
    @Binding var text: String
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(Theme.Fonts.body(12.5))
                .foregroundStyle(hovering || focused ? Theme.slate : Theme.muted)
                .lineLimit(1)
                .accessibilityHidden(true)  // spoken as the field's label instead
            TextField(placeholder, text: $text)
                .accessibilityLabel(label)
                .textFieldStyle(.plain)
                .font(Theme.Fonts.body(13.5))
                .foregroundStyle(Theme.slate)
                .focused($focused)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.surface2))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(
                    focused ? Theme.accent : (hovering ? Theme.line2 : Theme.line),
                    lineWidth: 1
                ))
        }
        .onHover { h in
            if h && ScrollActivity.isScrolling { return }
            hovering = h
        }
    }
}

/// Simple wrapping layout for chips and tags.
struct FlowHStack: Layout {
    var spacing: CGFloat = 6

    private func arrange(maxWidth: CGFloat, subviews: Subviews, wrapTolerance: CGFloat = 0) -> (size: CGSize, frames: [CGRect]) {
        let limit = maxWidth + wrapTolerance
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        var maxRowW: CGFloat = 0
        var frames: [CGRect] = []
        frames.reserveCapacity(subviews.count)

        for s in subviews {
            let natural = s.sizeThatFits(.unspecified)
            let sz = (maxWidth.isFinite && maxWidth > 0 && natural.width > maxWidth)
                ? s.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
                : natural
            if x > 0, x + sz.width > limit {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: sz))
            maxRowW = max(maxRowW, x + sz.width)
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
        return (CGSize(width: maxRowW, height: y + rowH), frames)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        return arrange(maxWidth: maxW, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(maxWidth: bounds.width, subviews: subviews, wrapTolerance: 0.5)
        for (s, frame) in zip(subviews, result.frames) {
            s.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }
}

// MARK: - Scrolling without hover churn or SwiftUI re-renders

/// Tracks AppKit scroll activity completely outside SwiftUI state so starting, continuing, or
/// ending a fast scroll NEVER invalidates any SwiftUI view body or triggers full-screen diffs.
/// Hover modifiers check `ScrollActivity.isScrolling`, and active spotlights + GPU-heavy views
/// subscribe for immediate notification when scroll begins and settles.
@MainActor
enum ScrollActivity {
    private(set) static var isScrolling = false
    private static var installed = false
    private static var wheelMonitor: Any?
    private static var lastScrollStamp: CFTimeInterval = 0
    private static var settleDelay: CFTimeInterval = 0.14
    private static var settleScheduled = false
    private static var activeSpotlights: [ObjectIdentifier: () -> Void] = [:]
    private static var scrollObservers: [ObjectIdentifier: (Bool) -> Void] = [:]

    static func install() {
        guard !installed else { return }
        installed = true

        wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated {
                Self.handleScrollWheel(event)
            }
            return event
        }

        let nc = NotificationCenter.default
        nc.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                markScrolling(settleAfter: 0.16)
            }
        }
        nc.addObserver(forName: NSScrollView.didLiveScrollNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                markScrolling(settleAfter: 0.14)
            }
        }
        nc.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                if isScrolling {
                    lastScrollStamp = CACurrentMediaTime()
                    settleDelay = 0.04
                    scheduleSettleCheck()
                }
            }
        }
    }

    static func registerActiveSpotlight(key: ObjectIdentifier, dismiss: @escaping () -> Void) {
        activeSpotlights[key] = dismiss
    }

    static func unregisterActiveSpotlight(key: ObjectIdentifier) {
        activeSpotlights.removeValue(forKey: key)
    }

    static func addScrollObserver(key: ObjectIdentifier, handler: @escaping (Bool) -> Void) {
        scrollObservers[key] = handler
    }

    static func removeScrollObserver(key: ObjectIdentifier) {
        scrollObservers.removeValue(forKey: key)
    }

    private static func handleScrollWheel(_ event: NSEvent) {
        if event.momentumPhase == .ended || event.momentumPhase == .cancelled {
            if isScrolling {
                lastScrollStamp = CACurrentMediaTime()
                settleDelay = 0.04
                scheduleSettleCheck()
            }
            return
        }
        let hasDelta = abs(event.scrollingDeltaX) > 0.1 || abs(event.scrollingDeltaY) > 0.1
        if hasDelta || event.phase == .began || event.phase == .changed || event.momentumPhase == .began || event.momentumPhase == .changed {
            markScrolling(settleAfter: 0.14)
        }
    }

    private static func markScrolling(settleAfter: CFTimeInterval) {
        lastScrollStamp = CACurrentMediaTime()
        settleDelay = settleAfter
        if !isScrolling {
            isScrolling = true
            let dismissals = Array(activeSpotlights.values)
            activeSpotlights.removeAll()
            for dismiss in dismissals { dismiss() }
            for observer in scrollObservers.values { observer(true) }
        }
        scheduleSettleCheck()
    }

    private static func scheduleSettleCheck() {
        guard !settleScheduled else { return }
        settleScheduled = true
        checkSettle()
    }

    private static func checkSettle() {
        let elapsed = CACurrentMediaTime() - lastScrollStamp
        let remaining = settleDelay - elapsed
        if remaining <= 0 {
            settleScheduled = false
            if isScrolling {
                isScrolling = false
                for observer in scrollObservers.values { observer(false) }
            }
            return
        }
        let wait = max(0.03, remaining)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            MainActor.assumeIsolated { Self.checkSettle() }
        }
    }
}

/// Vertical ScrollView wired into `ScrollActivity` so hover lighting pauses during scroll
/// without toggling SwiftUI `@State` or running `onScrollGeometryChange` on every frame.
struct HoverPausingScrollView<Content: View>: View {
    @ViewBuilder var content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
        ScrollActivity.install()
    }

    var body: some View {
        ScrollView {
            content
        }
        // Lists that fit their box hand the wheel to the page instead of rubber-banding in place.
        .scrollBounceBehavior(.basedOnSize)
    }
}

// MARK: - In-Memory Downsampled Thumbnail Cache (Reels / LazyVStack)

/// Caches downsampled remote thumbnails in memory so fast-scrolling `LazyVStack` rows never
/// re-fetch or decode full-resolution Instagram JPEGs on the main thread.
@MainActor
private enum ThumbImageCache {
    static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 240
        return c
    }()
    private static var inFlight: [String: Task<NSImage?, Never>] = [:]

    static func cached(key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    static func load(url: URL, maxPixelSize: Int) async -> NSImage? {
        let key = "\(url.absoluteString)#\(maxPixelSize)"
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if let task = inFlight[key] { return await task.value }

        let task = Task.detached(priority: .utility) { () -> NSImage? in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        inFlight[key] = task
        let result = await task.value
        inFlight.removeValue(forKey: key)
        if let result {
            cache.setObject(result, forKey: key as NSString)
        }
        return result
    }
}

/// Drop-in replacement for `AsyncImage` thumbnails inside fast-scrolling lists.
struct CachedThumbImage: View {
    var url: URL
    var width: CGFloat
    var height: CGFloat
    var cornerRadius: CGFloat = 6

    @State private var loaded: NSImage?

    private var maxPixelSize: Int { Int((max(width, height) * 2.5).rounded()) }
    private var cacheKey: String { "\(url.absoluteString)#\(maxPixelSize)" }

    var body: some View {
        let img = loaded ?? ThumbImageCache.cached(key: cacheKey)
        Group {
            if let img {
                Image(nsImage: img).resizable().scaledToFill()
            } else {
                Theme.track.opacity(0.5)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)  // thumbnails always sit next to the clip name
        .task(id: cacheKey) {
            if ThumbImageCache.cached(key: cacheKey) != nil { return }
            let fetched = await ThumbImageCache.load(url: url, maxPixelSize: maxPixelSize)
            if !Task.isCancelled, let fetched {
                loaded = fetched
            }
        }
    }
}
