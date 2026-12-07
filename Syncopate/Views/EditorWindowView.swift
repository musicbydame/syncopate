import AppKit
import SwiftUI

/// Free-edit window: media bin | canvas | clip inspector, with a multi-track timeline underneath.
/// The reel window stays the auto-sync flow; this one is for breakdowns, face cam over screen, anything.
struct EditorWindowView: View {
    @Environment(ProjectEditor.self) private var editor
    @State private var dropping = false

    var body: some View {
        VStack(spacing: 8) {
            EditorTopBar()
            HStack(spacing: 8) {
                MediaBin().frame(width: 260)
                EditorStage()
                EditorInspector().frame(width: 300)
            }
            EditorTimeline().frame(height: 300)
        }
        .padding(8)
        .background(Theme.obsidian.ignoresSafeArea())
        .background(Theme.sidebarGlow.ignoresSafeArea())
        .background(shortcuts)
        // Files dropped outside a track append to V1.
        .dropDestination(for: URL.self) { urls, _ in
            editor.add(urls)
            return true
        } isTargeted: { t in withAnimation(Theme.Motion.micro) { dropping = t } }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(4).allowsHitTesting(false)
            }
        }
    }

    private var shortcuts: some View {
        ZStack {
            key(.space) { editor.toggle() }
            key(.delete) { editor.deleteSelected() }
            key("k", .command) { editor.splitAtPlayhead() }
            key(.leftArrow) { editor.stepFrame(-1) }
            key(.rightArrow) { editor.stepFrame(1) }
            key("z", .command) { editor.undo() }
            key("z", [.command, .shift]) { editor.redo() }
        }
        .opacity(0)
        .allowsHitTesting(false)
    }

    private func key(_ k: KeyEquivalent, _ mods: EventModifiers = [], action: @escaping () -> Void) -> some View {
        Button("", action: action).keyboardShortcut(k, modifiers: mods).disabled(editor.typing)
    }
}

/// Captions for the Editor canvas, in a 9:16-wide column so landscape keeps reel-sized text. Used by preview and export.
struct EditorCaptionLayer: View {
    var project: Project
    var time: Double

    var body: some View {
        GeometryReader { g in
            CaptionOverlay(lines: project.captions, style: project.captionStyle, position: project.captionPosition,
                           size: project.captionSize, time: time)
                .frame(width: g.size.height * 9 / 16, height: g.size.height)
                .frame(maxWidth: .infinity)
        }
        .allowsHitTesting(false)
    }
}

private struct EditorTopBar: View {
    @Environment(ProjectEditor.self) private var editor

    var body: some View {
        HStack(spacing: 14) {
            Text("EDITOR").font(.system(size: 19, weight: .bold).width(.condensed)).tracking(1.2).foregroundStyle(Theme.slate)
            Picker("", selection: Binding(get: { editor.project.landscape }, set: { editor.setLandscape($0) })) {
                Text("9:16").tag(false)
                Text("16:9").tag(true)
            }
            .pickerStyle(.segmented).frame(width: 120).labelsHidden()
            .help("Canvas: vertical reel or landscape")
            Spacer()
            Button { editor.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!editor.canUndo).help("Undo (⌘Z)")
            Button { editor.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!editor.canRedo).help("Redo (⇧⌘Z)")
            ExportButton(progress: editor.exportProgress, disabled: editor.project.clips.isEmpty,
                         duration: editor.project.duration, landscape: editor.project.landscape) { try await editor.export($0) }
        }
        .buttonStyle(.plain)
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(Theme.slate)
        .padding(.leading, 84)  // clears the hidden title bar's traffic lights
        .padding(.trailing, 8)
        .frame(height: 52)
    }
}

/// Drop Folder clips to drag onto a track, plus Import for anything else on disk.
private struct MediaBin: View {
    @Environment(DropQueue.self) private var queue
    @Environment(ProjectEditor.self) private var editor

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHead("Media") {
                Button { editor.importFiles() } label: { Image(systemName: "plus").font(.system(size: 13, weight: .medium)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted)
                    .keyboardShortcut("i", modifiers: .command)
                    .help("Import clips onto V1, end to end (⌘I)")
            }
            .padding(.horizontal, 16).frame(height: 50)
            Divider().overlay(Theme.line)
            Text("Drag onto a track. V2 and up start as picture-in-picture, for a face cam. Double-click appends to V1.")
                .font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(queue.clips) { clip in
                        HStack(spacing: 10) {
                            if let thumb = clip.thumb {
                                CachedThumbImage(url: thumb, width: 44, height: 44, cornerRadius: 4)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(clip.name).font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.slate).lineLimit(1)
                                Text(Timecode.short(clip.duration)).font(Theme.Fonts.mono(11)).foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.surface2))
                        .contentShape(Rectangle())
                        .draggable(clip.url)
                        .onTapGesture(count: 2) { editor.add([clip.url]) }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .editorPanel()
    }
}

private struct EditorStage: View {
    @Environment(ProjectEditor.self) private var editor
    @AppStorage(Prefs.safeZones) private var zones = "ig"

    var body: some View {
        let canvas = editor.project.canvas
        VStack(spacing: 0) {
            ZStack {
                Color.black
                ZStack {
                    PlayerLayerView(player: editor.player)
                    EditorCaptionLayer(project: editor.project, time: editor.time)
                    if !editor.project.landscape { SafeZoneOverlay(mode: zones) }
                }
                .aspectRatio(canvas.width / canvas.height, contentMode: .fit)
                .onTapGesture { editor.toggle() }
                if editor.project.clips.isEmpty {
                    Text("Drop clips here or on a track below")
                        .font(Theme.Fonts.medium(14)).foregroundStyle(Theme.muted)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 14) {
                Button { editor.toggle() } label: { Image(systemName: editor.isPlaying ? "pause.fill" : "play.fill") }
                    .help("Play / Pause (Space)")
                Button { editor.splitAtPlayhead() } label: { Image(systemName: "scissors") }
                    .help("Split at playhead (⌘K)")
                Text(Timecode.smpte(editor.time)).foregroundStyle(Theme.slate)
                Rectangle().fill(Theme.line2).frame(width: 1, height: 14)
                Text(Timecode.smpte(editor.project.duration)).foregroundStyle(Theme.muted)
                Spacer()
            }
            .font(Theme.Fonts.mono(13, weight: .medium))
            .buttonStyle(.plain)
            .foregroundStyle(Theme.slate)
            .padding(.horizontal, 16)
            .frame(height: 48)
            .background(Theme.surface)
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        }
        .editorPanel()
    }
}

/// Clip | Captions | FX tabs. Picking a clip on the timeline switches to Clip.
private struct EditorInspector: View {
    @Environment(ProjectEditor.self) private var editor
    @State private var tab = "clip"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GlassSegmentBar(options: [("clip", "Clip"), ("captions", "Captions"), ("fx", "FX")], selection: $tab)
                .padding(.horizontal, 12).frame(height: 50)
            Divider().overlay(Theme.line)
            switch tab {
            case "clip": ClipInspector()
            case "captions": EditorCaptionsPanel()
            default: EditorFXPanel()
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .editorPanel()
        .onChange(of: editor.selection) { _, id in if id != nil { tab = "clip" } }
    }
}

/// CapCut-style FX applied to the whole Editor timeline (preview + export).
private struct EditorFXPanel: View {
    @Environment(ProjectEditor.self) private var editor

    var body: some View {
        let p = editor.project
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Running at 128 BPM").font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.muted)
                        Spacer()
                        if !p.fx.isEmpty {
                            MiniPillButton(title: "Clear", warning: true) { editor.change { $0.fx = [] } }
                        }
                    }
                    HStack(spacing: 8) {
                        Text("Intensity").font(Theme.Fonts.body(12)).foregroundStyle(Theme.muted)
                        Slider(value: Binding(
                            get: { editor.project.fxIntensity },
                            set: { v in editor.change(key: "fxIntensity") { $0.fxIntensity = v } }),
                               in: 0.25...1.5)
                            .tint(Theme.accent)
                        Text("\(Int((p.fxIntensity * 100).rounded()))%")
                            .font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.muted).frame(width: 38, alignment: .trailing)
                    }
                    HStack {
                        Text("Rate").font(Theme.Fonts.body(12)).foregroundStyle(Theme.muted)
                        Spacer()
                        GlassSegmentBar(options: [(0.5, "½×"), (1.0, "1×"), (2.0, "2×")], selection: Binding(
                            get: { p.fxSpeed },
                            set: { v in editor.change { $0.fxSpeed = v } }))
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.surface2))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line))

                ForEach(FX.Category.allCases, id: \.self) { cat in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(cat.rawValue.uppercased())
                            .font(Theme.Fonts.mono(10.5, weight: .medium))
                            .foregroundStyle(Theme.faint).tracking(0.8)
                        ForEach(FX.allCases.filter { $0.category == cat && $0 != .colorDrop }, id: \.self) { fx in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(fx.title).font(Theme.Fonts.medium(13)).foregroundStyle(Theme.slate)
                                    Text(fx.help).font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.faint)
                                }
                                Spacer(minLength: 4)
                                GlassSwitch(isOn: Binding(
                                    get: { p.fx.contains(fx) },
                                    set: { on in editor.change { if on { $0.fx.insert(fx) } else { $0.fx.remove(fx) } } }))
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }
}

/// Auto captions for the whole edit: transcribe, style, position, and the line list to fix words.
private struct EditorCaptionsPanel: View {
    @Environment(ProjectEditor.self) private var editor
    /// nil = every track; else just that track (usually the face cam).
    @State private var source: Int?
    @FocusState private var focused: CaptionLine.ID?

    var body: some View {
        let p = editor.project
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Listen to").font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                        Picker("", selection: $source) {
                            Text("All tracks").tag(Int?.none)
                            ForEach(0..<p.tracks, id: \.self) { t in Text("V\(t + 1) only").tag(Int?.some(t)) }
                        }
                        .labelsHidden().pickerStyle(.menu)
                    }
                    Text("Pick the face cam's track if music plays on another one.")
                        .font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.faint)
                    if let status = editor.captionStatus {
                        Text(status.label).font(Theme.Fonts.body(12)).foregroundStyle(Theme.muted)
                        ProgressView(value: status.progress).tint(Theme.accent)
                    }
                    HStack {
                        GlassOrbButton(title: editor.isTranscribing ? "Cancel" : p.captions.isEmpty ? "Auto Captions" : "Redo Captions",
                                       systemImage: editor.isTranscribing ? "xmark" : "captions.bubble",
                                       disabled: p.clips.isEmpty) {
                            editor.isTranscribing ? editor.cancelTranscribe() : editor.transcribeCaptions(track: source)
                        }
                        Spacer()
                        if !p.captions.isEmpty {
                            Button("Clear", role: .destructive) { editor.change { $0.captions = [] } }.buttonStyle(.plain).foregroundStyle(Theme.red)
                        }
                    }
                    if let error = editor.captionError {
                        Text(error).font(Theme.Fonts.body(12)).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Style").font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(CaptionStyle.allCases, id: \.self) { st in
                            StyleTile(style: st, selected: p.captionStyle == st) { editor.change { $0.captionStyle = st } }
                        }
                    }
                    GlassSegmentBar(options: CaptionPosition.allCases.map { ($0, $0.title) },
                                    selection: Binding(get: { p.captionPosition }, set: { v in editor.change { $0.captionPosition = v } }))
                    HStack {
                        Text("Size").font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                        Slider(value: Binding(get: { editor.project.captionSize }, set: { v in editor.change(key: "captionSize") { $0.captionSize = v } }),
                               in: 0.7...1.3)
                        Text("\(Int((p.captionSize * 100).rounded()))%").font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.slate)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Lines").font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                        Spacer()
                        Button { editor.addCaption() } label: { Image(systemName: "plus") }
                            .buttonStyle(.plain).foregroundStyle(Theme.accent).help("Add a line at the playhead")
                    }
                    ForEach(p.captions) { line in
                        CaptionRow(line: line, focused: $focused)
                    }
                }
            }
            .padding(16)
        }
        .onChange(of: focused) { _, f in editor.typing = f != nil }
        .onDisappear { editor.typing = false }
    }
}

/// One editable line. Typing edits a local draft so a trailing space survives until the next word.
private struct CaptionRow: View {
    @Environment(ProjectEditor.self) private var editor
    var line: CaptionLine
    var focused: FocusState<CaptionLine.ID?>.Binding
    @State private var draft = ""

    var body: some View {
        HStack(spacing: 6) {
            Button(Timecode.short(line.start)) { editor.seek(line.start) }
                .buttonStyle(.plain).font(Theme.Fonts.mono(11)).foregroundStyle(Theme.muted).frame(width: 34)
            TextField("", text: $draft)
                .textFieldStyle(.roundedBorder).font(Theme.Fonts.body(12))
                .focused(focused, equals: line.id)
                .onSubmit { focused.wrappedValue = nil }
                .onChange(of: draft) { _, v in
                    if v.split(whereSeparator: \.isWhitespace).joined(separator: " ") != line.text {
                        editor.editCaption(line.id, key: "text") { $0.retexted(v) }
                    }
                }
            Button { editor.deleteCaption(line.id) } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.plain).foregroundStyle(Theme.muted)
        }
        .onChange(of: line.text, initial: true) { _, t in if focused.wrappedValue != line.id { draft = t } }
    }
}

/// Layout and level for the selected clip.
private struct ClipInspector: View {
    @Environment(ProjectEditor.self) private var editor

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let c = editor.selected {
                ScrollView { controls(c).padding(16) }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Select a clip on the timeline").font(Theme.Fonts.medium(14)).foregroundStyle(Theme.slate)
                    Group {
                        Text("Drag a clip to move it, or up and down to change track.")
                        Text("Drag its edges to trim. Edges snap to other clips and the playhead.")
                        Text("⌘K splits at the playhead, Delete removes, ⌘Z undoes.")
                    }
                    .font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
        }
    }

    @ViewBuilder private func controls(_ c: TrackClip) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(c.name).font(Theme.Fonts.medium(14)).foregroundStyle(Theme.slate).lineLimit(2)
            Text("\(Timecode.smpte(c.start)) · \(Timecode.short(c.length))").font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.muted)
            if c.hasVideo {
                Picker("Layout", selection: binding(c, \.fill, "fill")) {
                    Text("Fill").tag(true)
                    Text("Picture in picture").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden()
                if !c.fill {
                    slider("Size", c, \.scale, 0.15...1)
                    slider("Horizontal", c, \.x, 0...1)
                    slider("Vertical", c, \.y, 0...1)
                    HStack(spacing: 6) {
                        Text("Corner").font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                        Spacer()
                        ForEach([("arrow.up.left", 0.0, 0.0), ("arrow.up.right", 1, 0), ("arrow.down.left", 0, 1), ("arrow.down.right", 1, 1)], id: \.0) { icon, cx, cy in
                            Button { corner(c, cx, cy) } label: { Image(systemName: icon).frame(width: 26, height: 22) }
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }
            slider("Volume", c, \.volume, 0...1)
            HStack {
                Button("Split at Playhead") { editor.splitAtPlayhead() }
                Button("Delete", role: .destructive) { editor.deleteSelected() }
            }
        }
    }

    private func corner(_ c: TrackClip, _ cx: Double, _ cy: Double) {
        let p = c.corner(cx, cy, canvas: editor.project.canvas)
        editor.update(c.id) { ($0.x, $0.y) = p }
    }

    private func binding<V>(_ c: TrackClip, _ kp: WritableKeyPath<TrackClip, V>, _ key: String) -> Binding<V> {
        Binding(get: { editor.selected?[keyPath: kp] ?? c[keyPath: kp] }, set: { v in editor.update(c.id, key: key) { $0[keyPath: kp] = v } })
    }

    private func slider(_ label: String, _ c: TrackClip, _ kp: WritableKeyPath<TrackClip, Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                Spacer()
                Text("\(Int((c[keyPath: kp] * 100).rounded()))%").font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.slate)
            }
            Slider(value: binding(c, kp, label), in: range)
        }
    }
}

// MARK: Timeline

private struct EditorTimeline: View {
    @Environment(ProjectEditor.self) private var editor
    private let laneH: CGFloat = 54, headerW: CGFloat = 70, rulerH: CGFloat = 28, capH: CGFloat = 34

    var body: some View {
        @Bindable var editor = editor
        let p = editor.project
        let zoom = CGFloat(editor.zoom)
        let width = CGFloat(max(p.duration, 30) + 20) * zoom
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { editor.addTrack() } label: { Label("Track", systemImage: "plus") }
                    .help("Add a video track on top")
                Spacer()
                Image(systemName: "minus.magnifyingglass").foregroundStyle(Theme.muted)
                Slider(value: $editor.zoom, in: 8...240).frame(width: 160)
                Image(systemName: "plus.magnifyingglass").foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain).font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.slate)
            .padding(.horizontal, 12).frame(height: 34)
            Divider().overlay(Theme.line)
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: rulerH)
                        HStack(spacing: 6) {
                            Text("T1").font(Theme.Fonts.mono(12, weight: .medium)).foregroundStyle(Theme.slate)
                            Button { editor.addCaption() } label: { Image(systemName: "plus").font(.system(size: 10, weight: .semibold)) }
                                .buttonStyle(.plain).foregroundStyle(Theme.accent).help("Add a caption at the playhead")
                        }
                        .frame(width: headerW, height: capH)
                        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                        ForEach((0..<p.tracks).reversed(), id: \.self) { t in
                            Text("V\(t + 1)").font(Theme.Fonts.mono(12, weight: .medium)).foregroundStyle(Theme.slate)
                                .frame(width: headerW, height: laneH)
                                .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                        }
                    }
                    .overlay(alignment: .trailing) { Rectangle().fill(Theme.line).frame(width: 1) }
                    ScrollView(.horizontal) {
                        ZStack(alignment: .topLeading) {
                            VStack(spacing: 0) {
                                EditorRuler(zoom: Double(zoom))
                                    .frame(width: width, height: rulerH)
                                    .contentShape(Rectangle())
                                    .gesture(DragGesture(minimumDistance: 0).onChanged { editor.seek(Double($0.location.x / zoom)) })
                                Rectangle().fill(Theme.surface3).frame(width: width, height: capH)
                                    .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                                ForEach((0..<p.tracks).reversed(), id: \.self) { t in lane(t, width: width, zoom: zoom) }
                            }
                            ForEach(p.captions) { line in
                                CaptionChip(line: line, zoom: zoom, height: capH - 8).offset(y: rulerH + 4)
                            }
                            ForEach(p.clips) { c in
                                ClipBlock(clip: c, zoom: zoom, laneH: laneH, y: y)
                            }
                            Rectangle().fill(Theme.accent).frame(width: 2, height: rulerH + capH + laneH * CGFloat(p.tracks))
                                .offset(x: CGFloat(editor.time) * zoom - 1)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
        }
        .editorPanel()
    }

    private func y(_ track: Int) -> CGFloat { rulerH + capH + CGFloat(editor.project.tracks - 1 - track) * laneH }

    private func lane(_ t: Int, width: CGFloat, zoom: CGFloat) -> some View {
        Rectangle()
            .fill(t % 2 == 0 ? Theme.surface : Theme.surface3)
            .frame(width: width, height: laneH)
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { loc in
                editor.selection = nil
                editor.seek(Double(loc.x / zoom))
            }
            .dropDestination(for: URL.self) { urls, loc in
                editor.add(urls, track: t, at: Double(loc.x / zoom))
                return true
            }
    }
}

/// A caption line on T1: click to jump there, drag to move it, right-click to delete. Text is edited in the Captions tab.
private struct CaptionChip: View {
    @Environment(ProjectEditor.self) private var editor
    var line: CaptionLine
    var zoom: CGFloat
    var height: CGFloat
    @State private var dx: CGFloat = 0

    var body: some View {
        let live = editor.time >= line.start && editor.time < line.end
        Text(line.text).font(Theme.Fonts.body(10.5)).foregroundStyle(Theme.slate).lineLimit(1)
            .padding(.horizontal, 4)
            .frame(width: max(10, CGFloat(line.end - line.start) * zoom), height: height, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 3).fill(live ? Theme.accent.opacity(0.35) : Theme.accentTint))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.accent.opacity(0.45)))
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .offset(x: CGFloat(line.start) * zoom + dx)
            .onTapGesture { editor.seek(line.start) }
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { dx = max($0.translation.width, -CGFloat(line.start) * zoom) }
                .onEnded { _ in
                    let shift = Double(dx / zoom)
                    dx = 0
                    editor.editCaption(line.id) { $0.retimed(start: $0.start + shift, end: $0.end + shift) }
                })
            .contextMenu { Button("Delete Caption", role: .destructive) { editor.deleteCaption(line.id) } }
            .help(line.text)
    }
}

/// One clip on the timeline: drag to move (and across tracks), drag an edge to trim, right-click for actions.
private struct ClipBlock: View {
    @Environment(ProjectEditor.self) private var editor
    var clip: TrackClip
    var zoom: CGFloat
    var laneH: CGFloat
    var y: (Int) -> CGFloat
    /// The clip as it would be after the drag in flight; committed (or rejected on overlap) on release.
    @State private var ghost: TrackClip?

    private enum Part { case left, body, right }

    var body: some View {
        let c = ghost ?? clip
        let selected = editor.selection == clip.id
        let tint = clip.hasVideo ? Theme.violet : Theme.music
        HStack(spacing: 0) {
            edge(.left)
            HStack(spacing: 5) {
                Image(systemName: clip.hasVideo ? (clip.fill ? "film" : "pip") : "waveform")
                Text(clip.name).lineLimit(1)
            }
            .font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.slate)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(drag(.body))
            .onHover { $0 ? NSCursor.openHand.push() : NSCursor.pop() }
            edge(.right)
        }
        .frame(width: max(10, CGFloat(c.length) * zoom), height: laneH - 10)
        .background(RoundedRectangle(cornerRadius: 5).fill(tint.opacity(selected ? 0.5 : 0.3)))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? Theme.accent : tint.opacity(0.6), lineWidth: selected ? 2 : 1))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .opacity(ghost == nil ? 1 : 0.85)
        .offset(x: CGFloat(c.start) * zoom, y: y(c.track) + 5)
        .onTapGesture { editor.selection = clip.id }
        .contextMenu {
            Button("Split at Playhead") { editor.selection = clip.id; editor.splitAtPlayhead() }
            if clip.hasVideo {
                Button(clip.fill ? "Picture in Picture" : "Fill Frame") { editor.update(clip.id) { $0.fill.toggle() } }
            }
            Button("Delete", role: .destructive) { editor.selection = clip.id; editor.deleteSelected() }
        }
        .help(clip.name)
    }

    private func edge(_ part: Part) -> some View {
        Rectangle().fill(Theme.accent.opacity(0.6)).frame(width: 5)
            .contentShape(Rectangle().inset(by: -2))
            .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .gesture(drag(part))
    }

    /// Nearest snap point within 8 pt of `t`.
    private func snap(_ t: Double, _ points: [Double]) -> Double? {
        points.filter { abs($0 - t) * Double(zoom) < 8 }.min { abs($0 - t) < abs($1 - t) }
    }

    private func drag(_ part: Part) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                editor.selection = clip.id
                let points = editor.project.snapPoints(excluding: clip.id, playhead: editor.time)
                let dt = Double(v.translation.width / zoom)
                var g = clip
                switch part {
                case .body:
                    let raw = max(0, clip.start + dt)
                    let byIn = snap(raw, points), byOut = snap(raw + clip.length, points).map { $0 - clip.length }
                    let best = [byIn, byOut].compactMap { $0 }.min { abs($0 - raw) < abs($1 - raw) }
                    g.start = max(0, best ?? raw)
                    g.track = min(max(0, clip.track - Int((v.translation.height / laneH).rounded())), editor.project.tracks - 1)
                case .left:
                    var start = snap(clip.start + dt, points) ?? clip.start + dt
                    start = min(max(start, clip.start - clip.sourceIn, 0), clip.end - 0.1)
                    g.start = start
                    g.sourceIn = clip.sourceIn + (start - clip.start)
                    g.length = clip.end - start
                case .right:
                    let end = snap(clip.end + dt, points) ?? clip.end + dt
                    g.length = min(max(end - clip.start, 0.1), clip.sourceDuration - clip.sourceIn)
                }
                ghost = g
            }
            .onEnded { _ in
                if let g = ghost { editor.update(clip.id) { $0 = g } }
                ghost = nil
            }
    }
}

private struct EditorRuler: View {
    var zoom: Double
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            // Label roughly every 80 pt.
            let step = [0.5, 1, 2, 5, 10, 15, 30, 60].first { $0 * zoom >= 80 } ?? 120
            let tick = Theme.resolve(Theme.line2, for: scheme), label = Theme.resolve(Theme.muted, for: scheme)
            var t = 0.0
            while t * zoom <= size.width {
                let x = t * zoom
                ctx.fill(Path(CGRect(x: x, y: size.height - 8, width: 1, height: 8)), with: .color(tick))
                ctx.draw(Text(Timecode.short(t)).font(Theme.Fonts.mono(10.5)).foregroundStyle(label),
                         at: CGPoint(x: x + 3, y: 10), anchor: .leading)
                t += step
            }
        }
    }
}
