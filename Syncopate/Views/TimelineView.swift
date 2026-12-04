import AppKit
import SwiftUI

/// Full-width 3-track timeline: Video (filmstrip + trim) · Master (waveform, beat grid, drop) · Overlay (reserved).
struct TimelineView: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    @AppStorage(Prefs.hapticSnap) private var haptics = true
    var clip: Clip?

    @State private var lastSnap: Double?
    private let headerWidth: CGFloat = 132
    private let rulerHeight: CGFloat = 44
    private let lanes: [(id: String, name: String)] = [("V1", "Video"), ("A1", "Master"), ("FX", "Overlay")]

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                Color.clear.frame(height: rulerHeight)
                ForEach(lanes, id: \.id) { lane in
                    HStack(spacing: 8) {
                        Text(lane.id).font(Theme.Fonts.mono(12, weight: .medium)).foregroundStyle(Theme.slate)
                        Text(lane.name).font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                        Spacer()
                    }
                    .padding(.leading, 16)
                    .frame(maxHeight: .infinity)
                    .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                }
            }
            .frame(width: headerWidth)
            .overlay(alignment: .trailing) { Rectangle().fill(Theme.line).frame(width: 1) }

            GeometryReader { g in
                let width = g.size.width - 16
                let duration = clip?.duration ?? 0
                let x = { (t: Double) in duration > 0 ? CGFloat(t / duration) * width : 0 }
                VStack(spacing: 0) {
                    Ruler(duration: duration).frame(height: rulerHeight)
                    lane { videoLane(width: width, x: x) }
                    lane { MasterLane(clip: clip, x: x) }
                    lane {
                        if let lines = clip?.edit.captions, !lines.isEmpty {
                            captionBlocks(lines, x: x)
                        } else {
                            Text("Hooks · Captions · FX")
                                .font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.faint)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                .padding(.leading, 8)
                        }
                    }
                }
                .coordinateSpace(name: "timelineContent")
                .padding(.trailing, 16)
                .overlay(alignment: .topLeading) {
                    if duration > 0 {
                        Playhead()
                            .offset(x: x(min(playback.time, duration)) - 6)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in scrub(to: Double(min(max(v.location.x / width, 0), 1)) * duration, width: width, duration: duration) }
                    .onEnded { _ in lastSnap = nil })
            }
            .padding(.leading, 8)
        }
        .editorPanel()
    }

    private func captionBlocks(_ lines: [CaptionLine], x: @escaping (Double) -> CGFloat) -> some View {
        ZStack(alignment: .leading) {
            ForEach(lines) { line in
                let w = max(2, x(line.end) - x(line.start))
                Text(line.text)
                    .font(Theme.Fonts.body(10.5)).foregroundStyle(Theme.slate)
                    .lineLimit(1).padding(.horizontal, 5)
                    .frame(width: w, height: 22, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Theme.accentTint))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.accent.opacity(0.45)))
                    .clipped()
                    .offset(x: x(line.start))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func lane<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .frame(maxHeight: .infinity)
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    /// Magnetic scrub: within 8 px of a beat or the drop, the playhead locks on with a trackpad tick.
    private func scrub(to t: Double, width: CGFloat, duration: Double) {
        guard duration > 0 else { return }
        var target = t
        var snapped: Double?
        if let grid = clip?.analysis?.grid {
            let points = grid.beats + (grid.drop.map { [$0] } ?? [])
            if let near = points.min(by: { abs($0 - t) < abs($1 - t) }), abs(near - t) / duration * Double(width) < 8 {
                target = near
                snapped = near
            }
        }
        if let snapped, snapped != lastSnap, haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        lastSnap = snapped
        playback.seek(target)
    }

    @ViewBuilder private func videoLane(width: CGFloat, x: @escaping (Double) -> CGFloat) -> some View {
        if let clip, let duration = clip.duration, duration > 0 {
            GeometryReader { g in
                let h = g.size.height - 12
                let strip = clip.analysis?.filmstrip.map { URL(fileURLWithPath: $0) } ?? []
                let frames = strip.isEmpty ? (clip.thumb.map { [$0] } ?? []) : strip
                let tiles = max(1, Int(ceil(g.size.width / h)))
                ZStack(alignment: .leading) {
                    HStack(spacing: 0) {
                        ForEach(0..<tiles, id: \.self) { i in
                            if !frames.isEmpty {
                                CachedThumbImage(url: frames[min(frames.count - 1, i * frames.count / tiles)], width: h, height: h, cornerRadius: 0)
                            }
                        }
                    }
                    .frame(width: g.size.width, height: h, alignment: .leading)
                    .clipped()
                    // Dim what's trimmed away.
                    Rectangle().fill(.black.opacity(0.55)).frame(width: x(clip.edit.trimIn))
                    Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, width - x(clip.trimOut)))
                        .offset(x: x(clip.trimOut))
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Theme.violet, lineWidth: 2)
                        .frame(width: max(12, x(clip.trimOut) - x(clip.edit.trimIn)))
                        .offset(x: x(clip.edit.trimIn))
                        .allowsHitTesting(false)
                    trimHandle(clip, edge: .leading, x: x(clip.edit.trimIn), width: width, duration: duration)
                    trimHandle(clip, edge: .trailing, x: x(clip.trimOut) - 10, width: width, duration: duration)
                }
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .padding(.vertical, 6)
            }
        } else {
            Color.clear
        }
    }

    private func trimHandle(_ clip: Clip, edge: HorizontalEdge, x: CGFloat, width: CGFloat, duration: Double) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(Theme.violet)
            .overlay(Capsule().fill(.white.opacity(0.85)).frame(width: 2, height: 14))
            .frame(width: 10)
            .offset(x: x)
            .onHover { inside in inside ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timelineContent"))
                .onChanged { v in
                    let t = Double(min(max(v.location.x / width, 0), 1)) * duration
                    queue.updateEdit(clip.id, persist: false) { e in
                        if edge == .leading { e.trimIn = min(t, clip.trimOut - 0.5) }
                        else { e.trimOut = max(t, e.trimIn + 0.5) }
                    }
                    playback.seek(edge == .leading ? t : max(clip.edit.trimIn, t - 0.01))
                }
                .onEnded { _ in queue.updateEdit(clip.id) { _ in } })
    }
}

/// Waveform, beat grid, drop marker and the sync lock badge.
private struct MasterLane: View {
    var clip: Clip?
    var x: (Double) -> CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let a = clip?.analysis
        ZStack(alignment: .topTrailing) {
            Canvas { ctx, size in
                guard let a, let duration = clip?.duration, duration > 0 else { return }
                let wave = Theme.resolve(clip?.isLinked == true ? Theme.music : Theme.muted, for: scheme)
                let mid = size.height / 2
                if !a.peaks.isEmpty {
                    let step = size.width / CGFloat(a.peaks.count)
                    var path = Path()
                    for (i, p) in a.peaks.enumerated() {
                        let h = max(1, CGFloat(min(p, 1)) * (size.height / 2 - 6))
                        path.addRect(CGRect(x: CGFloat(i) * step, y: mid - h, width: max(1, step * 0.8), height: h * 2))
                    }
                    ctx.fill(path, with: .color(wave.opacity(0.75)))
                }
                if let grid = a.grid {
                    let tick = Theme.resolve(Theme.amber, for: scheme)
                    for (i, b) in grid.beats.enumerated() {
                        let bx = x(b)
                        let bar = i % 4 == 0
                        ctx.fill(Path(CGRect(x: bx, y: 0, width: 1, height: bar ? size.height : 8)), with: .color(tick.opacity(bar ? 0.45 : 0.7)))
                    }
                    if let drop = grid.drop {
                        let dx = x(drop)
                        let accent = Theme.resolve(Theme.accent, for: scheme)
                        ctx.fill(Path(CGRect(x: dx - 1, y: 0, width: 2, height: size.height)), with: .color(accent))
                        ctx.draw(Text("DROP").font(Theme.Fonts.mono(10, weight: .medium)).foregroundStyle(accent),
                                 at: CGPoint(x: dx + 5, y: size.height - 9), anchor: .leading)
                    }
                }
            }
            if let clip {
                LockBadge(clip: clip).padding(6)
            }
        }
    }
}

/// `🔒 0.0 ms`: on sync, counts down from the raw detected offset to the residual nudge.
private struct LockBadge: View {
    var clip: Clip
    @State private var shown: Double = 0

    var body: some View {
        let linked = clip.isLinked
        HStack(spacing: 5) {
            Image(systemName: linked ? "lock.fill" : "lock.open")
            if linked {
                CountingText(value: shown, suffix: " ms")
            } else {
                Text(clip.status == .processing ? "Syncing…" : "Unlinked")
            }
        }
        .font(Theme.Fonts.mono(11.5, weight: .medium))
        .foregroundStyle(linked ? Theme.mint : Theme.muted)
        .padding(.horizontal, 8).frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 4).fill(Theme.surface2.opacity(0.9)))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(linked ? Theme.mint.opacity(0.35) : Theme.line, lineWidth: 1))
        .onChange(of: clip.analysis?.offset, initial: true) { _, offset in
            guard let offset, linked else { return }
            shown = abs(offset) * 1000
            withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 1.2)) { shown = clip.edit.nudge * 1000 }
        }
        .onChange(of: clip.edit.nudge) { _, n in withAnimation(Theme.Motion.short) { shown = n * 1000 } }
    }
}

/// Animatable number so the badge visibly settles instead of jumping.
struct CountingText: View, Animatable {
    var value: Double
    var suffix = ""
    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(String(format: "%.1f", value) + suffix).monospacedDigit()
    }
}

/// Time ruler with major labels and minor ticks; spacing adapts to clip length.
private struct Ruler: View {
    var duration: Double
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            guard duration > 0 else { return }
            let step = [0.5, 1, 2, 5, 10, 15, 30, 60, 120].first { duration / $0 <= 14 } ?? 300
            let minor = step / 5
            let tick = Theme.resolve(Theme.line2, for: scheme)
            let label = Theme.resolve(Theme.muted, for: scheme)
            var t = 0.0
            while t <= duration + 0.0001 {
                let x = CGFloat(t / duration) * size.width
                let major = abs(t / step - (t / step).rounded()) < 0.001
                let h: CGFloat = major ? 10 : 5
                ctx.fill(Path(CGRect(x: x, y: size.height - h, width: 1, height: h)), with: .color(tick))
                if major {
                    ctx.draw(Text(Timecode.short(t)).font(Theme.Fonts.mono(11)).foregroundStyle(label),
                             at: CGPoint(x: x + 3, y: 14), anchor: .leading)
                }
                t += minor
            }
        }
    }
}

private struct Playhead: View {
    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 3).fill(Theme.accent).frame(width: 12, height: 14)
            Rectangle().fill(Theme.accent).frame(width: 2)
        }
        .frame(width: 12)
        .padding(.top, 26)
    }
}
