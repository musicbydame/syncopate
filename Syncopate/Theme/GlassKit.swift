import AppKit
import ImageIO
import SwiftUI

extension View {
    /// VoiceOver name and hover tooltip for an icon-only control; the tooltip shows the shortcut when there is one.
    func iconLabel(_ name: String, key: String? = nil) -> some View {
        accessibilityLabel(name).help(key.map { "\(name) (\($0))" } ?? name)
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
                .font(.system(size: 14, weight: .semibold))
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

/// A status label with a small color marker.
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
        case .violet: Theme.accent
        case .coral: Theme.audience
        case .amber: Theme.business
        case .mint: Theme.mint
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Rectangle().fill(fg).frame(width: 6, height: 6)
            Text(text)
                .font(Theme.Fonts.medium(12.5))
                .foregroundStyle(fg)
        }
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
            if let fix { EditorButton(title: fix, action: action) }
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

struct EditorButtonStyle: ButtonStyle {
    var primary = false
    var active = false
    var warning = false
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let danger = warning || configuration.role == .destructive
        let highlighted = enabled && (hovering || configuration.isPressed)
        let shape = RoundedRectangle(cornerRadius: 2)
        return configuration.label
            .font(.system(size: primary ? 13 : 12, weight: primary ? .semibold : .medium))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(danger ? Theme.red : primary ? Theme.accentInk : active ? Theme.accent : Theme.slate)
            .padding(.horizontal, primary ? 12 : 8)
            .frame(height: primary ? 32 : 28)
            .background(shape.fill(primary ? Theme.accent : active ? Theme.accentTint : highlighted ? Theme.hover : Theme.surface2))
            .overlay(shape.strokeBorder(danger ? Theme.red : active ? Theme.accent : highlighted ? Theme.silver : primary ? .clear : Theme.line2))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.48 : configuration.isPressed ? 0.75 : 1)
            .onHover { hovering = $0 }
            .animation(Theme.Motion.micro, value: hovering)
    }
}

struct EditorButton: View {
    var title: String
    var systemImage: String? = nil
    var primary = false
    var active = false
    var warning = false
    var disabled = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
        }
        .buttonStyle(EditorButtonStyle(primary: primary, active: active, warning: warning))
        .disabled(disabled)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct EditorSegments<T: Hashable>: View {
    var options: [(T, String)]
    @Binding var selection: T
    @State private var hovered: T?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, label in
                let selected = selection == value
                Button {
                    withAnimation(Theme.Motion.micro) { selection = value }
                } label: {
                    Text(label)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(selected ? Theme.accent : hovered == value ? Theme.slate : Theme.muted)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(selected ? Theme.accentTint : hovered == value ? Theme.hover : Theme.surface3)
                        .overlay(alignment: .bottom) {
                            if selected { Rectangle().fill(Theme.accent).frame(height: 2) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .onHover { inside in
                    if inside { hovered = value } else if hovered == value { hovered = nil }
                }
            }
        }
        .border(Theme.line)
        .accessibilityElement(children: .contain)
    }
}

/// Flat square pop-up menu; replaces `Picker(.menu)`, which macOS draws as a capsule.
struct EditorPicker<T: Hashable, Content: View>: View {
    var label: String
    var title: String
    @Binding var selection: T
    @ViewBuilder var content: Content

    var body: some View {
        Menu {
            Picker(label, selection: $selection) { content }.pickerStyle(.inline).labelsHidden()
        } label: {
            Text(title).font(.system(size: 12, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 2).fill(Theme.surface2))
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.line2))
        .accessibilityLabel(label)
        .accessibilityValue(title)
    }
}

/// Hairline track with a square thumb; replaces the capsule-knob system `Slider`.
struct EditorSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var onEditingChanged: (Bool) -> Void = { _ in }
    @Environment(\.isEnabled) private var enabled
    @State private var dragging = false

    init(value: Binding<Double>, in range: ClosedRange<Double>, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        _value = value
        self.range = range
        self.onEditingChanged = onEditingChanged
    }

    var body: some View {
        GeometryReader { g in
            let span = range.upperBound - range.lowerBound
            let f = span > 0 ? (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / span : 0
            let thumb: CGFloat = 8
            let x = f * (g.size.width - thumb)
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.line2).frame(height: 2)
                Rectangle().fill(Theme.accent).frame(width: x + thumb / 2, height: 2)
                Rectangle().fill(dragging ? Theme.accent : Theme.slate)
                    .frame(width: thumb, height: 14)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    if !dragging { dragging = true; onEditingChanged(true) }
                    let t = min(max((d.location.x - thumb / 2) / max(g.size.width - thumb, 1), 0), 1)
                    value = range.lowerBound + t * span
                }
                .onEnded { _ in dragging = false; onEditingChanged(false) })
        }
        .frame(minWidth: 60, minHeight: 18, maxHeight: 18)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityRepresentation { Slider(value: $value, in: range, onEditingChanged: onEditingChanged) }
    }
}

extension View {
    func editorInput() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Theme.surface3)
            .border(Theme.line2)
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
        case .violet: Theme.accent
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
        HStack(spacing: 24) {
            ForEach(options, id: \.0) { val, label in
                let isOn = selection == val
                let isHov = hovered == val
                Button {
                    withAnimation(Theme.Motion.micro) { selection = val }
                } label: {
                    VStack(spacing: 0) {
                        Text(label)
                            .font(.system(size: 13, weight: .medium))
                            .fixedSize()
                            .foregroundStyle(isOn ? accent : isHov ? Theme.slate : Theme.muted)
                            .frame(height: 38)
                        Color.clear.frame(height: 3)
                            .overlay {
                                if isOn {
                                    Rectangle().fill(accent).matchedGeometryEffect(id: "selection", in: underline)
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

/// Labeled input with a visible focus border.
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
                .background(RoundedRectangle(cornerRadius: 2).fill(Theme.surface3))
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(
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

/// Tracks AppKit scroll activity outside SwiftUI state so scrolling never triggers hover churn.
@MainActor
enum ScrollActivity {
    private(set) static var isScrolling = false
    private static var installed = false
    private static var wheelMonitor: Any?
    private static var lastScrollStamp: CFTimeInterval = 0
    private static var settleDelay: CFTimeInterval = 0.14
    private static var settleScheduled = false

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
            MainActor.assumeIsolated { markScrolling(settleAfter: 0.16) }
        }
        nc.addObserver(forName: NSScrollView.didLiveScrollNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { markScrolling(settleAfter: 0.14) }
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
        if !isScrolling { isScrolling = true }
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
            if isScrolling { isScrolling = false }
            return
        }
        let wait = max(0.03, remaining)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            MainActor.assumeIsolated { Self.checkSettle() }
        }
    }
}

// MARK: - In-Memory Downsampled Thumbnail Cache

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
    var cornerRadius: CGFloat = 2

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
        .clipShape(RoundedRectangle(cornerRadius: min(cornerRadius, 2)))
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
