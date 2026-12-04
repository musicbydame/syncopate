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
            let shift = clip?.edit.nudge ?? 0  // beats were found at nudge 0; they move with the master
            let points = (grid.beats + (grid.drop.map { [$0] } ?? [])).map { $0 - shift }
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

/// Waveform, beat grid, drop marker and the sync badge. Free edit: drag the lane to slide the master.
private struct MasterLane: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    @Environment(\.colorScheme) private var scheme
    @AppStorage(Prefs.autoSync) private var autoSync = true
    var clip: Clip?
    var x: (Double) -> CGFloat
    /// Seconds of slide while a free-edit drag is in flight; committed to `nudge` on release.
    @State private var drag = 0.0

    var body: some View {
        let free = !autoSync && clip?.isLinked == true
        let shift = (clip?.edit.nudge ?? 0) + drag
        ZStack(alignment: .topTrailing) {
            Canvas { ctx, size in
                guard let clip, let a = clip.analysis, let duration = clip.duration, duration > 0 else { return }
                let mid = size.height / 2
                // Grid sits behind the wave: faint bar lines, short beat ticks top and bottom.
                if let grid = a.grid {
                    let tick = Theme.resolve(Theme.amber, for: scheme)
                    for (i, b) in grid.beats.enumerated() {
                        let bx = x(b - shift)
                        guard bx >= 0, bx <= size.width else { continue }
                        if i % 4 == 0 {
                            ctx.fill(Path(CGRect(x: bx, y: 0, width: 1, height: size.height)), with: .color(tick.opacity(0.22)))
                        }
                        ctx.fill(Path(CGRect(x: bx, y: 0, width: 1, height: 5)), with: .color(tick.opacity(0.7)))
                        ctx.fill(Path(CGRect(x: bx, y: size.height - 5, width: 1, height: 5)), with: .color(tick.opacity(0.7)))
                    }
                }
                if !a.peaks.isEmpty {
                    let wave = Theme.resolve(clip.isLinked ? Theme.music : Theme.muted, for: scheme)
                    let top = max(a.peaks.max() ?? 1, 1e-6)
                    let pitch: CGFloat = 3, barWidth: CGFloat = 2
                    let played = x(playback.time), trimIn = x(clip.edit.trimIn), trimOut = x(clip.trimOut)
                    var lit = Path(), ahead = Path(), cut = Path()
                    for j in 0..<Int(size.width / pitch) {
                        let x0 = CGFloat(j) * pitch
                        let t0 = Double(x0 / size.width) * duration, t1 = Double((x0 + pitch) / size.width) * duration
                        // peaksRate: whole master, so read at the current offset; else peaks span the clip.
                        let (s0, s1) = a.peaksRate.map { r in ((a.offset + shift + t0) * r, (a.offset + shift + t1) * r) }
                            ?? (t0 / duration * Double(a.peaks.count), t1 / duration * Double(a.peaks.count))
                        let i0 = max(0, Int(s0)), i1 = min(a.peaks.count, max(i0 + 1, Int(s1.rounded(.up))))
                        guard i0 < i1 else { continue }
                        let v = CGFloat(a.peaks[i0..<i1].max()! / top)
                        let h = max(1, pow(v, 0.8) * (mid - 7))
                        let bar = Path(roundedRect: CGRect(x: x0, y: mid - h, width: barWidth, height: h * 2), cornerRadius: 1)
                        if x0 < trimIn || x0 > trimOut { cut.addPath(bar) } else if x0 < played { lit.addPath(bar) } else { ahead.addPath(bar) }
                    }
                    ctx.fill(cut, with: .color(wave.opacity(0.18)))
                    ctx.fill(ahead, with: .color(wave.opacity(0.5)))
                    ctx.fill(lit, with: .color(wave))
                }
                if let drop = a.grid?.drop {
                    let dx = x(drop - shift)
                    let accent = Theme.resolve(Theme.accent, for: scheme)
                    ctx.fill(Path(CGRect(x: dx - 1, y: 0, width: 2, height: size.height)), with: .color(accent))
                    ctx.draw(Text("DROP").font(Theme.Fonts.mono(10, weight: .medium)).foregroundStyle(accent),
                             at: CGPoint(x: dx + 5, y: size.height - 9), anchor: .leading)
                }
            }
            if let clip {
                LockBadge(clip: clip, free: free, position: (clip.analysis?.offset ?? 0) + shift).padding(6)
            }
        }
        .contentShape(Rectangle())
        .onHover { inside in if free { inside ? NSCursor.openHand.push() : NSCursor.pop() } }
        .highPriorityGesture(DragGesture(minimumDistance: 2)
            .onChanged { v in
                guard let duration = clip?.duration, duration > 0 else { return }
                drag = -Double(v.translation.width / x(duration)) * duration  // drag right = master plays later
            }
            .onEnded { _ in
                guard let clip else { return }
                if drag != 0 { queue.slideMaster(clip.id, by: drag) }
                drag = 0
            }, including: free ? .all : .none)
    }
}

/// Auto: `🔒 0.0 ms`, counting down from the raw detected offset to the residual nudge. Free: where the master sits.
private struct LockBadge: View {
    var clip: Clip
    var free: Bool
    /// Master time at the clip's first frame.
    var position: Double
    @State private var shown: Double = 0

    var body: some View {
        let linked = clip.isLinked
        HStack(spacing: 5) {
            Image(systemName: free ? "hand.draw" : linked ? "lock.fill" : "lock.open")
            if free {
                Text(String(format: "Free %+.2f s", position)).monospacedDigit()
            } else if linked {
                CountingText(value: shown, suffix: " ms")
            } else {
                Text(clip.status == .processing ? "Syncing…" : "Unlinked")
            }
        }
        .font(Theme.Fonts.mono(11.5, weight: .medium))
        .foregroundStyle(free ? Theme.accent : linked ? Theme.mint : Theme.muted)
        .padding(.horizontal, 8).frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 4).fill(Theme.surface2.opacity(0.9)))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(free ? Theme.accent.opacity(0.35) : linked ? Theme.mint.opacity(0.35) : Theme.line, lineWidth: 1))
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
