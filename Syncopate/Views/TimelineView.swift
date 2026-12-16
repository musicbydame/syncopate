import AppKit
import SwiftUI

/// Full-width 3-track timeline: Video (filmstrip + trim) · Master (waveform, beat grid, drop) · Captions (editable sections).
struct TimelineView: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    @AppStorage(Prefs.hapticSnap) private var haptics = true
    var clip: Clip?
    var openInEditor: (Clip) -> Void = { _ in }

    @State private var lastSnap: Double?
    @State private var editingCaption: CaptionLine.ID?
    @State private var zoomScale: CGFloat = 1.0
    private let headerWidth: CGFloat = 132
    private let rulerHeight: CGFloat = 40
    private let videoH: CGFloat = 52
    private let audioH: CGFloat = 50
    private let captionH: CGFloat = 34
    private let fxRowH: CGFloat = 32

    var body: some View {
        let fxCount = clip?.edit.fxTrackCount ?? 1
        let fxTotalH = fxRowH * CGFloat(fxCount)
        let totalH = rulerHeight + videoH + audioH + captionH + fxTotalH

        ScrollView(.vertical) {
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: 4) {
                        Text("TRACKS")
                            .font(Theme.Fonts.mono(10, weight: .medium)).tracking(0.8)
                            .foregroundStyle(Theme.muted)
                        Spacer(minLength: 2)
                        Button { zoomScale = max(1, zoomScale / 1.5) } label: {
                            Image(systemName: "minus.magnifyingglass").font(.system(size: 10))
                        }
                        .buttonStyle(.plain).foregroundStyle(zoomScale > 1.01 ? Theme.slate : Theme.muted)
                        .disabled(zoomScale <= 1.01)
                        .iconLabel("Zoom out timeline")
                        Button { zoomScale = min(8, zoomScale * 1.5) } label: {
                            Image(systemName: "plus.magnifyingglass").font(.system(size: 10))
                        }
                        .buttonStyle(.plain).foregroundStyle(zoomScale < 7.99 ? Theme.slate : Theme.muted)
                        .disabled(zoomScale >= 7.99)
                        .iconLabel("Zoom in timeline")
                    }
                    .padding(.leading, 16).padding(.trailing, 8)
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: rulerHeight)
                    .background(Theme.surface2)
                    trackHeader(id: "V1", name: "Video", height: videoH)
                    trackHeader(id: "A1", name: "Audio", height: audioH)
                    trackHeader(id: "T1", name: "Captions", height: captionH) {
                        if let clip {
                            Button { addCaption(clip) } label: { Image(systemName: "plus").font(.system(size: 11, weight: .semibold)) }
                                .buttonStyle(.plain).foregroundStyle(Theme.accent)
                                .padding(.trailing, 10)
                                .iconLabel("Add caption")
                        }
                    }
                    ForEach((0..<fxCount).reversed(), id: \.self) { t in
                        trackHeader(id: "FX\(t + 1)", name: "Effects", height: fxRowH, accent: Theme.amber)
                    }
                }
                .frame(width: headerWidth)
                .overlay(alignment: .trailing) { Rectangle().fill(Theme.line).frame(width: 1) }

                GeometryReader { g in
                    let width = max(1, (g.size.width - 16) * zoomScale)
                    let duration = clip?.duration ?? 0
                    let x = { (t: Double) in duration > 0 ? CGFloat(t / duration) * width : 0 }
                    let fxY = { (track: Int) in CGFloat(fxCount - 1 - track) * fxRowH }
                    ScrollView(.horizontal, showsIndicators: zoomScale > 1.01) {
                        VStack(spacing: 0) {
                            Ruler(duration: duration).frame(height: rulerHeight).accessibilityHidden(true)
                            lane(height: videoH) { videoLane(width: width, x: x) }
                            lane(height: audioH) { MasterLane(clip: clip, x: x) }
                            lane(height: captionH) {
                                ZStack(alignment: .leading) {
                                    if let clip, !clip.edit.captions.isEmpty {
                                        ForEach(clip.edit.captions) { line in
                                            CaptionBlock(clip: clip, line: line, x: x, width: width, duration: duration, editing: $editingCaption)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            }
                            ZStack(alignment: .topLeading) {
                                VStack(spacing: 0) {
                                    ForEach((0..<fxCount).reversed(), id: \.self) { t in
                                        Rectangle()
                                            .fill(t % 2 == 0 ? Color.clear : Theme.surface2.opacity(0.45))
                                            .frame(height: fxRowH)
                                            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                                            .contentShape(Rectangle())
                                            .dropDestination(for: String.self) { items, loc in
                                                guard let clip, duration > 0, let raw = items.first, let fx = FX.fromDragPayload(raw) else { return false }
                                                let at = Double(min(max(loc.x / max(width, 1), 0), 1)) * duration
                                                queue.addFXClip(fx, to: clip.id, at: at, track: t)
                                                return true
                                            }
                                    }
                                }
                                if let clip, !clip.edit.fxClips.isEmpty {
                                    ForEach(clip.edit.fxClips) { item in
                                        SyncFXBlock(clip: clip, item: item, x: x, width: width, duration: duration,
                                                    fxRowH: fxRowH, fxCount: fxCount, fxY: fxY)
                                    }
                                }
                            }
                            .frame(height: fxTotalH, alignment: .topLeading)
                        }
                        .frame(width: width, alignment: .leading)
                        .coordinateSpace(name: "timelineContent")
                        .padding(.trailing, 16)
                        .overlay(alignment: .topLeading) {
                            if duration > 0 {
                                TimelineCursor(time: { min(playback.time, duration) }, scale: width / duration)
                                    .frame(height: max(0, totalH - 22), alignment: .top)
                                    .padding(.top, 22)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                AppRouter.clearTextFocus()
                                queue.clearTimelineSelection()
                                scrub(to: Double(min(max(v.location.x / width, 0), 1)) * duration, width: width, duration: duration)
                            }
                            .onEnded { _ in lastSnap = nil })
                    }
                }
                .frame(height: totalH)
                .padding(.leading, 8)
            }
        }
        .editorPanel()
    }

    private func trackHeader<Trailing: View>(id: String, name: String, height: CGFloat, accent: Color? = nil,
                                             @ViewBuilder trailing: () -> Trailing = { EmptyView() }) -> some View {
        HStack(spacing: 8) {
            if let accent { Rectangle().fill(accent).frame(width: 3) }
            Text(id).font(Theme.Fonts.mono(12, weight: .medium)).foregroundStyle(Theme.slate)
            Text(name).font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
            Spacer()
            trailing()
        }
        .padding(.leading, accent == nil ? 16 : 0)
        .frame(height: height)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func addCaption(_ clip: Clip) {
        let line = Captions.manual("New caption", at: playback.time)
        queue.updateEdit(clip.id) { $0.captions = Captions.normalized($0.captions + [line]) }
        queue.selectCaption(line.id)
        editingCaption = line.id
    }

    private func lane<C: View>(height: CGFloat, @ViewBuilder _ content: () -> C) -> some View {
        content()
            .frame(height: height)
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
                let h = max(12, g.size.height - 12)
                let strip = clip.analysis?.filmstrip.map { URL(fileURLWithPath: $0) } ?? []
                let frames = strip.isEmpty ? (clip.thumb.map { [$0] } ?? []) : strip
                let tiles = max(1, Int(ceil(max(1, g.size.width) / h)))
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
                    RoundedRectangle(cornerRadius: 2)
                        .strokeBorder(Theme.accent, lineWidth: 2)
                        .frame(width: max(12, x(clip.trimOut) - x(clip.edit.trimIn)))
                        .offset(x: x(clip.edit.trimIn))
                        .allowsHitTesting(false)
                    trimHandle(clip, edge: .leading, x: x(clip.edit.trimIn), width: width, duration: duration)
                    trimHandle(clip, edge: .trailing, x: x(clip.trimOut) - 10, width: width, duration: duration)
                }
                .clipShape(RoundedRectangle(cornerRadius: 2))
                .padding(.vertical, 6)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("\(clip.name), \(Timecode.short(clip.edit.trimIn))–\(Timecode.short(clip.trimOut))")
                .dropDestination(for: String.self) { items, loc in
                    guard duration > 0, let raw = items.first, let fx = FX.fromDragPayload(raw) else { return false }
                    let at = Double(min(max(loc.x / max(width, 1), 0), 1)) * duration
                    queue.addFXClip(fx, to: clip.id, at: at)
                    return true
                }
                .contextMenu {
                    Button("Set In Point at Playhead") {
                        let t = min(playback.time, clip.trimOut - 0.5)
                        queue.updateEdit(clip.id) { $0.trimIn = max(0, t) }
                    }
                    Button("Set Out Point at Playhead") {
                        let t = max(playback.time, clip.edit.trimIn + 0.5)
                        queue.updateEdit(clip.id) { $0.trimOut = min(duration, t) }
                    }
                    if clip.analysis?.grid?.drop != nil {
                        Button("Snap In to 4 Bars Before Drop") { queue.snapTrimBeforeDrop(clip.id) }
                    }
                    if clip.analysis?.grid != nil {
                        Button("Snap Out to Next Beat") { queue.snapTrimOutToBeat(clip.id, after: playback.time) }
                    }
                    Button("Reset Trim") { queue.updateEdit(clip.id) { $0.trimIn = 0; $0.trimOut = nil } }
                    Divider()
                    Button("Open in Editor (Split & Cut)") { openInEditor(clip) }
                    Button("Auto-Transcribe Captions") { queue.autoTranscribe(clip.id) }
                    Divider()
                    Button("Copy") { queue.copyToPasteboard(clip.id) }
                    Button("Duplicate") { queue.duplicate(clip.id) }
                    Button("Copy Edits (FX, Style, Mix)") { queue.copyAttributes(clip.id) }
                    Button("Paste Edits") { queue.pasteAttributes(to: clip.id) }
                        .disabled(queue.copiedAttributes == nil)
                    Divider()
                    Button("Link Audio File…") { queue.pickMaster(for: clip.id) }
                    Button("Re-Sync Audio") { queue.resync(clip.id) }
                    if clip.isLinked {
                        Button("Unlink Audio File") { queue.unlinkMaster(clip.id) }
                    }
                    Divider()
                    Button("Reset All Edits") { queue.resetEdit(clip.id) }
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([clip.url]) }
                    Divider()
                    Button("Remove from Timeline", role: .destructive) { queue.clearFromTimeline() }
                }
            }
        } else {
            Color.clear
        }
    }

    private func trimHandle(_ clip: Clip, edge: HorizontalEdge, x: CGFloat, width: CGFloat, duration: Double) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Theme.accent)
            .overlay(Rectangle().fill(Theme.accentInk).frame(width: 2, height: 14))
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

/// One caption section: drag to move, drag an edge to retime, double-click to type, right-click to delete.
private struct CaptionBlock: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    var clip: Clip
    var line: CaptionLine
    var x: (Double) -> CGFloat
    var width: CGFloat
    var duration: Double
    @Binding var editing: CaptionLine.ID?
    /// The line as it was when the drag began, so the drag is applied once, not compounded per event.
    @State private var origin: CaptionLine?
    @State private var draft = ""

    private enum Part { case left, body, right }

    var body: some View {
        let w = max(14, x(line.end) - x(line.start))
        let live = playback.time >= line.start && playback.time < line.end
        let selected = queue.selectedCaption == line.id
        HStack(spacing: 0) {
            edge(.left)
            Text(line.text)
                .font(Theme.Fonts.body(10.5)).foregroundStyle(Theme.slate)
                .lineLimit(1).padding(.horizontal, 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .highPriorityGesture(drag(.body))
                .onTapGesture(count: 2) { queue.selectCaption(line.id); editing = line.id }
                .onTapGesture {
                    AppRouter.clearTextFocus()
                    queue.selectCaption(line.id)
                    playback.seek(line.start)
                }
                .onHover { $0 ? NSCursor.openHand.push() : NSCursor.pop() }
            edge(.right)
        }
        .frame(width: w, height: 22)
        .background(RoundedRectangle(cornerRadius: 2).fill(selected ? Theme.accent.opacity(0.45) : (live ? Theme.accent.opacity(0.35) : Theme.accentTint)))
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.accent.opacity(selected || editing == line.id ? 1 : 0.45), lineWidth: selected ? 1.5 : 1))
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .offset(x: x(line.start))
        .popover(isPresented: Binding(get: { editing == line.id }, set: { if !$0 { editing = nil } }), arrowEdge: .top) {
            TextField("Caption", text: $draft)
                .editorInput().frame(width: 260).padding(10)
                .onAppear { draft = line.text }
                .onSubmit { editing = nil }
                .onChange(of: draft) { _, v in
                    if v.split(whereSeparator: \.isWhitespace).joined(separator: " ") != line.text { save(line.retexted(v)) }
                }
        }
        .contextMenu {
            Button("Edit Text") { editing = line.id }
            Button("Delete Caption", role: .destructive) {
                queue.updateEdit(clip.id) { $0.captions.removeAll { $0.id == line.id } }
                if queue.selectedCaption == line.id { queue.selectCaption(nil) }
            }
        }
        .help(line.text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Caption: \(line.text), \(Timecode.short(line.start))–\(Timecode.short(line.end))")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { playback.seek(line.start) }
        .accessibilityAction(named: "Edit Text") { editing = line.id }
    }

    private func edge(_ part: Part) -> some View {
        Rectangle().fill(Theme.accent.opacity(0.7)).frame(width: 4)
            .contentShape(Rectangle().inset(by: -2))
            .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .highPriorityGesture(drag(part))
    }

    private func drag(_ part: Part) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("timelineContent"))
            .onChanged { v in
                if origin == nil { AppRouter.clearTextFocus() }
                let base = origin ?? line
                if origin == nil { origin = base }
                let dt = Double(v.translation.width / max(width, 1)) * duration
                let moved: CaptionLine
                switch part {
                case .body:
                    let shift = min(max(dt, -base.start), duration - base.end)
                    moved = base.retimed(start: base.start + shift, end: base.end + shift)
                case .left: moved = base.retimed(start: min(max(0, base.start + dt), base.end - 0.1), end: base.end)
                case .right: moved = base.retimed(start: base.start, end: min(max(base.start + 0.1, base.end + dt), duration))
                }
                save(moved, persist: false)
                playback.seek(part == .right ? moved.end - 0.01 : moved.start)
            }
            .onEnded { _ in
                origin = nil
                queue.updateEdit(clip.id) { $0.captions = Captions.normalized($0.captions) }
            }
    }

    private func save(_ l: CaptionLine, persist: Bool = true) {
        queue.updateEdit(clip.id, persist: persist) { e in
            guard let i = e.captions.firstIndex(where: { $0.id == l.id }) else { return }
            e.captions[i] = l
            if persist { e.captions = Captions.normalized(e.captions) }
        }
    }
}

/// One timed FX span on the Sync timeline: click to select, drag body to move across time or FX layers, drag edges to resize.
private struct SyncFXBlock: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    var clip: Clip
    var item: FXClip
    var x: (Double) -> CGFloat
    var width: CGFloat
    var duration: Double
    var fxRowH: CGFloat
    var fxCount: Int
    var fxY: (Int) -> CGFloat
    @State private var ghost: FXClip?

    private enum Part { case left, body, right }

    var body: some View {
        let f = ghost ?? item
        let w = max(20, x(f.end) - x(f.start))
        let live = playback.time >= f.start && playback.time < f.end
        let selected = queue.selectedFX == item.id
        let clampedTrack = min(max(0, f.track), max(0, fxCount - 1))
        HStack(spacing: 0) {
            edge(.left)
            HStack(spacing: 4) {
                Image(systemName: "sparkles").font(.system(size: 9))
                Text(f.fx.title).font(Theme.Fonts.medium(10.5)).lineLimit(1)
            }
            .foregroundStyle(Theme.slate)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .highPriorityGesture(drag(.body))
            .onTapGesture {
                AppRouter.clearTextFocus()
                queue.selectFX(item.id)
                playback.seek(f.start)
            }
            .onHover { $0 ? NSCursor.openHand.push() : NSCursor.pop() }
            edge(.right)
        }
        .frame(width: w, height: fxRowH - 8)
        .background(RoundedRectangle(cornerRadius: 2).fill(Theme.amber.opacity(selected ? 0.58 : (live ? 0.45 : 0.28))))
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(selected ? Theme.slate : Theme.amber.opacity(live ? 1 : 0.7), lineWidth: selected ? 1.5 : 1))
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .offset(x: x(f.start), y: fxY(clampedTrack) + 4)
        .contextMenu {
            Button("Stretch to Full Clip") {
                save(item.retimed(start: clip.edit.trimIn, end: clip.trimOut))
            }
            Button("Duplicate") {
                queue.addFXClip(item.fx, to: clip.id, at: item.end, track: item.track, duration: item.duration,
                                intensity: item.intensity, speed: item.speed)
            }
            Divider()
            Button("Delete FX", role: .destructive) {
                queue.updateEdit(clip.id) { $0.fxClips.removeAll { $0.id == item.id } }
                if queue.selectedFX == item.id { queue.selectFX(nil) }
            }
        }
        .help("FX\(clampedTrack + 1) · \(item.fx.title) (\(Timecode.short(f.start))–\(Timecode.short(f.end)))")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.fx.title) effect on FX\(clampedTrack + 1), \(Timecode.short(f.start))–\(Timecode.short(f.end))")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { queue.selectFX(item.id); playback.seek(f.start) }
    }

    private func edge(_ part: Part) -> some View {
        Rectangle().fill(Theme.amber.opacity(0.85)).frame(width: 5)
            .contentShape(Rectangle().inset(by: -2))
            .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .highPriorityGesture(drag(part))
    }

    private func drag(_ part: Part) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("timelineContent"))
            .onChanged { v in
                if ghost == nil { AppRouter.clearTextFocus() }
                if queue.selectedFX != item.id { queue.selectFX(item.id) }
                let dt = Double(v.translation.width / max(width, 1)) * duration
                var moved: FXClip
                switch part {
                case .body:
                    let shift = min(max(dt, -item.start), duration - item.end)
                    moved = item.retimed(start: item.start + shift, end: item.end + shift)
                    let dTrack = -Int((v.translation.height / fxRowH).rounded())
                    moved.track = max(0, min(max(0, fxCount - 1), item.track + dTrack))
                case .left:
                    moved = item.retimed(start: min(max(0, item.start + dt), item.end - 0.15), end: item.end)
                case .right:
                    moved = item.retimed(start: item.start, end: min(max(item.start + 0.15, item.end + dt), duration))
                }
                ghost = moved
                playback.seek(part == .right ? moved.end - 0.01 : moved.start)
            }
            .onEnded { _ in
                if let g = ghost { save(g, persist: true) }
                ghost = nil
            }
    }

    private func save(_ f: FXClip, persist: Bool = true) {
        queue.updateFXClip(f.id, in: clip.id, persist: persist) { $0 = f }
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
        let top = max(clip?.analysis?.peaks.max() ?? 1, 1e-6)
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
            .accessibilityHidden(true)
            if let clip {
                LockBadge(clip: clip, free: free, position: (clip.analysis?.offset ?? 0) + shift).padding(6)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Track audio")
        .contentShape(Rectangle())
        .onHover { inside in if free { inside ? NSCursor.openHand.push() : NSCursor.pop() } }
        .highPriorityGesture(DragGesture(minimumDistance: 2)
            .onChanged { v in
                guard let duration = clip?.duration, duration > 0 else { return }
                let span = x(duration)
                guard span > 0 else { return }
                drag = -Double(v.translation.width / span) * duration  // drag right = master plays later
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
        .background(RoundedRectangle(cornerRadius: 2).fill(Theme.surface2))
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(free ? Theme.accent.opacity(0.35) : linked ? Theme.mint.opacity(0.35) : Theme.line, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .help(free ? "Free position" : linked ? "Sync offset" : "Unlinked")
        .onChange(of: clip.analysis?.offset, initial: true) { _, offset in
            guard let offset, linked else { return }
            shown = abs(offset) * 1000
            withAnimation(Theme.Motion.enter) { shown = clip.edit.nudge * 1000 }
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
            let maxLabels = max(4, Int(size.width / 70))
            let step = [0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120].first { duration / $0 <= Double(maxLabels) } ?? 300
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

/// Observe the playback clock here so each tick needn't lay out every track again.
struct TimelineCursor: View {
    var time: () -> Double
    var scale: CGFloat

    var body: some View {
        let t = time()
        return Playhead(time: t, x: t * scale).offset(x: t * scale - 6)
    }
}

/// Playhead line with a lit timecode flag (`m:ss.ss`); shared by the sync and editor timelines.
struct Playhead: View {
    var time: Double
    /// Playhead x inside its container; near the left edge the flag slides right so it isn't clipped.
    var x: CGFloat = .infinity

    var body: some View {
        VStack(spacing: 0) {
            let cs = Int((time * 100).rounded())  // round once so 59.996 shows 1:00.00, not 0:60.00
            Text(String(format: "%d:%02d.%02d", cs / 6000, cs / 100 % 60, cs % 100))
                .font(Theme.Fonts.mono(11, weight: .semibold))
                .foregroundStyle(Theme.accentInk)
                .padding(.horizontal, 7)
                .frame(height: 18)
                .background(Rectangle().fill(Theme.accent))
                .fixedSize()
                .offset(x: max(0, 28 - x))  // shortcut: assumes a ~56 pt flag; fine until timecodes pass 9:59
            Rectangle().fill(Theme.accent).frame(width: 2)
        }
        .frame(width: 12)
    }
}
