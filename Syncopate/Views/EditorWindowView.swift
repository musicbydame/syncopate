import AppKit
import SwiftUI

/// Free-edit workspace embedded in the main window: media bin | canvas | inspector, with multi-track timeline underneath.
struct EditorWindowView: View {
    let railOpen: Bool
    let inspectorOpen: Bool
    @Environment(ProjectEditor.self) private var editor

    var body: some View {
        VStack(spacing: 8) {
            if !editor.missing.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.red)
                    Text(editor.missing.count == 1 ? "1 missing file" : "\(editor.missing.count) missing files")
                        .font(Theme.Fonts.medium(12.5)).foregroundStyle(Theme.slate)
                    Spacer()
                    EditorButton(title: "Relink…") { editor.relink() }
                }
                .padding(.horizontal, 16)
                .frame(height: 38)
                .editorPanel()
            }
            EditingWorkspace(railOpen: railOpen, inspectorOpen: inspectorOpen, media: {
                MediaBin()
            }, stage: {
                EditorStage()
            }, tools: {
                EditorInspector()
            }, tracks: {
                EditorTimeline()
            }, defaultHeight: 302)
        }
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

/// Drop Folder clips to drag onto a track, plus Import for anything else on disk.
private struct MediaBin: View {
    @Environment(DropQueue.self) private var queue
    @Environment(ProjectEditor.self) private var editor

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHead("Media") {
                Button { editor.importFiles() } label: { Image(systemName: "plus").font(.system(size: 13, weight: .medium)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted)
                        .iconLabel("Import clips", key: "⌘I")
            }
            .padding(.horizontal, 16).frame(height: 50)
            Divider().overlay(Theme.line)
            ScrollView {
                LazyVStack(spacing: 6) {
                    if queue.clips.isEmpty {
                        ContentUnavailableView {
                            Label("No drop clips", systemImage: "film.stack")
                        } description: {
                            Text("Import a video or music file directly onto the timeline.")
                        } actions: {
                            EditorButton(title: "Import…") { editor.importFiles() }
                        }
                    }
                    ForEach(queue.clips) { clip in
                        HStack(spacing: 10) {
                            if let thumb = clip.thumb {
                                CachedThumbImage(url: thumb, width: 44, height: 44, cornerRadius: 2)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(clip.name).font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.slate).lineLimit(1)
                                Text(Timecode.short(clip.duration)).font(Theme.Fonts.mono(11)).foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 2).fill(Theme.surface2))
                        .contentShape(Rectangle())
                        .draggable(clip.url)
                        .onTapGesture(count: 2) { editor.add([clip.url]) }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction(named: "Add to timeline") { editor.add([clip.url]) }
                        .contextMenu {
                            Button("Add to V1 (Main)") { editor.add([clip.url], track: 0) }
                            Button("Add to V2 (Overlay)") { editor.add([clip.url], track: 1) }
                            Divider()
                            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([clip.url]) }
                        }
                    }
                }
                .padding(12)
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
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Preview")
                .accessibilityAddTraits(.updatesFrequently)
                .aspectRatio(canvas.width / canvas.height, contentMode: .fit)
                .onTapGesture {
                    AppRouter.clearTextFocus()
                    editor.toggle()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 10) {
                if !editor.project.landscape {
                    Button {
                        let order = ["off", "ig", "tiktok", "both"]
                        zones = order[((order.firstIndex(of: zones) ?? 0) + 1) % order.count]
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: zones == "off" ? "rectangle.dashed" : "rectangle.inset.filled")
                            Text(["ig": "IG Reels", "tiktok": "TikTok", "both": "Both"][zones] ?? "Safe")
                                .font(Theme.Fonts.body(12))
                                .lineLimit(1)
                        }
                        .foregroundStyle(zones == "off" ? Theme.muted : Theme.slate)
                    }
                    .accessibilityLabel("Safe zones")
                    .accessibilityValue(["ig": "IG Reels", "tiktok": "TikTok", "both": "Both"][zones] ?? "Off")
                    .help("Cycle safe zones (IG Reels / TikTok / Both / Off)")
                }
                Spacer(minLength: 4)
                Button { AppRouter.clearTextFocus(); editor.toggle() } label: { Image(systemName: editor.isPlaying ? "pause.fill" : "play.fill") }
                    .accessibilityLabel(editor.isPlaying ? "Pause" : "Play")
                    .help("Play / Pause (Space)")
                Button { editor.splitAtPlayhead() } label: { Image(systemName: "scissors") }
                    .iconLabel("Split at playhead", key: "⌘K")
                HStack(spacing: 8) {
                    Text(Timecode.smpte(editor.time)).foregroundStyle(Theme.slate)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            Rectangle().fill(Theme.line2).frame(width: 1, height: 14)
                            Text(Timecode.smpte(editor.project.duration)).foregroundStyle(Theme.muted)
                        }
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
                Spacer(minLength: 4)
                Button { editor.exportFCPXML() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.up")
                        Text("FCPXML").font(Theme.Fonts.body(12)).lineLimit(1)
                    }
                    .foregroundStyle(editor.project.clips.isEmpty ? Theme.faint : Theme.muted)
                }
                .disabled(editor.project.clips.isEmpty)
                .help("Export FCPXML 1.10 for Final Cut Pro, DaVinci Resolve, or Premiere Pro")
            }
            .font(Theme.Fonts.mono(13, weight: .medium))
            .buttonStyle(.plain)
            .foregroundStyle(Theme.slate)
            .padding(.horizontal, 18)
            .transportBar()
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
            EditorialTabBar(options: [("clip", "Clip"), ("captions", "Captions"), ("fx", "FX")], selection: $tab)
                .accessibilityLabel("Inspector")
                .padding(.horizontal, 16).frame(height: 50)
            PresetChips { p in
                var q = editor.project; q.apply(p); return q == editor.project
            } apply: { p in editor.change { $0.apply(p) } }
                .padding(12)
            Divider().overlay(Theme.line)
            Group {
                switch tab {
                case "clip": ClipInspector()
                case "captions": EditorCaptionsPanel()
                default: EditorFXPanel()
                }
            }
            .id(tab)
            .transition(.opacity)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .editorPanel()
        .onChange(of: editor.selection) { _, ids in if !ids.isEmpty { tab = "clip" } }
        .onChange(of: editor.selectedFX) { _, id in if id != nil { tab = "fx" } }
        .onChange(of: editor.selectedCaption) { _, id in if id != nil { tab = "captions" } }
    }
}

/// CapCut / TikTok-style visual FX gallery for the Editor: hover to preview on stock footage, drag onto tracks or click to add.
private struct EditorFXPanel: View {
    @Environment(ProjectEditor.self) private var editor
    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        let p = editor.project
        let sel = editor.selectedFXClip
        let activeIntensity = sel?.intensity ?? p.fxIntensity
        let activeSpeed = sel?.speed ?? p.fxSpeed
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        if let sel {
                            Text("FX\(sel.track + 1)")
                                .font(Theme.Fonts.mono(10, weight: .semibold))
                                .foregroundStyle(Theme.accentInk)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Rectangle().fill(Theme.amber))
                            Text(sel.fx.title)
                                .font(Theme.Fonts.medium(12)).foregroundStyle(Theme.slate).lineLimit(1)
                            Spacer()
                            EditorButton(title: "Delete", warning: true) { editor.deleteFXClip(sel.id) }
                        } else {
                            Text("NEW FX DEFAULTS")
                                .font(Theme.Fonts.mono(10, weight: .medium)).foregroundStyle(Theme.faint).tracking(0.6)
                            Spacer()
                            if !p.fxClips.isEmpty || !p.fx.isEmpty {
                                EditorButton(title: "Clear all", warning: true) {
                                    editor.change { $0.fxClips = []; $0.fx = [] }
                                    editor.selectFX(nil)
                                }
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        Text("Intensity").font(Theme.Fonts.body(12)).foregroundStyle(Theme.muted)
                        EditorSlider(value: Binding(
                            get: { activeIntensity },
                            set: { v in
                                if let sel {
                                    editor.updateFXClip(sel.id, key: "intensity") { $0.intensity = v }
                                } else {
                                    editor.change(key: "fxIntensity") { $0.fxIntensity = v }
                                }
                            }),
                               in: 0.25...1.5)
                            .tint(Theme.accent)
                            .accessibilityLabel("Intensity")
                        Text("\(Int((activeIntensity * 100).rounded()))%")
                            .font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.muted).frame(width: 38, alignment: .trailing)
                    }
                    HStack {
                        Text("Rate").font(Theme.Fonts.body(12)).foregroundStyle(Theme.muted)
                        Spacer()
                        EditorSegments(options: [(0.5, "½×"), (1.0, "1×"), (2.0, "2×")], selection: Binding(
                            get: { activeSpeed },
                            set: { v in
                                if let sel {
                                    editor.updateFXClip(sel.id, key: "speed") { $0.speed = v }
                                } else {
                                    editor.change { $0.fxSpeed = v }
                                }
                            }))
                        .accessibilityLabel("Rate")
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 2).fill(Theme.surface2))
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(sel != nil ? Theme.amber.opacity(0.65) : Theme.line))

                ForEach(FX.Category.allCases, id: \.self) { cat in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(cat.rawValue.uppercased())
                            .font(Theme.Fonts.mono(10.5, weight: .medium))
                            .foregroundStyle(Theme.faint).tracking(0.8)
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(FX.allCases.filter { $0.category == cat && $0 != .colorDrop }, id: \.self) { fx in
                                let count = p.fxClips.filter { $0.fx == fx }.count
                                FXPreviewTile(fx: fx, intensity: p.fxIntensity, speed: p.fxSpeed, count: count) {
                                    editor.addFXClip(fx)
                                }
                            }
                        }
                    }
                }

                if !p.fxClips.isEmpty {
                    Divider().overlay(Theme.line)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("APPLIED (\(p.fxClips.count))")
                            .font(Theme.Fonts.mono(10.5, weight: .medium)).foregroundStyle(Theme.faint).tracking(0.8)
                        ForEach(p.fxClips.sorted { a, b in a.track != b.track ? a.track > b.track : a.start < b.start }) { item in
                            let isSel = editor.selectedFX == item.id
                            HStack(spacing: 8) {
                                Button {
                                    editor.selectFX(item.id)
                                    editor.seek(item.start)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text("FX\(item.track + 1)")
                                            .font(Theme.Fonts.mono(9.5, weight: .semibold))
                                            .foregroundStyle(isSel ? Theme.accentInk : Theme.amber)
                                            .padding(.horizontal, 4).padding(.vertical, 1)
                                            .background(Rectangle().fill(isSel ? Theme.amber : Theme.amber.opacity(0.16)))
                                        Text(item.fx.title).font(Theme.Fonts.medium(12)).foregroundStyle(Theme.slate)
                                        Text("\(Timecode.short(item.start))–\(Timecode.short(item.end))")
                                            .font(Theme.Fonts.mono(10.5)).foregroundStyle(Theme.muted)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                Button { editor.deleteFXClip(item.id) } label: {
                                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.faint)
                                }
                                .buttonStyle(.plain).iconLabel("Remove \(item.fx.title)")
                            }
                            .padding(.horizontal, 8).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 2).fill(isSel ? Theme.amber.opacity(0.18) : Theme.surface2))
                            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(isSel ? Theme.amber : .clear))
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
    private var source: Project.CaptionInput {
        get { editor.captionInput }
        nonmutating set { editor.captionInput = newValue }
    }
    @FocusState private var focused: CaptionLine.ID?

    var body: some View {
        let p = editor.project
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Listen to").font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                        EditorPicker(label: "Listen to", title: source.title, selection: Binding(get: { source }, set: { source = $0; editor.captionError = nil })) {
                            ForEach([Project.CaptionInput.mix, .camera, .music], id: \.self) { input in
                                Text(input.title).tag(input)
                            }
                            Divider()
                            ForEach(0..<p.tracks, id: \.self) { t in
                                Text("V\(t + 1) only").tag(Project.CaptionInput.track(t))
                            }
                        }
                        .disabled(editor.isTranscribing)
                        .onChange(of: p.tracks, initial: true) { _, count in
                            if case .track(let t) = source, t >= count { source = .mix }
                        }
                    }
                    if let status = editor.captionStatus {
                        Text(status.label).font(Theme.Fonts.body(12)).foregroundStyle(Theme.muted)
                        ProgressView(value: status.progress).tint(Theme.accent)
                    }
                    HStack {
                        EditorButton(title: editor.isTranscribing ? "Cancel" : p.captions.isEmpty ? "Auto Captions" : "Redo Captions",
                                       systemImage: editor.isTranscribing ? "xmark" : "captions.bubble",
                                       disabled: p.clips.isEmpty) {
                            editor.isTranscribing ? editor.cancelTranscribe() : editor.transcribeCaptions(input: source)
                        }
                        Spacer()
                        if !p.captions.isEmpty {
                            Button("Clear", role: .destructive) { editor.change { $0.captions = [] } }.buttonStyle(.plain).foregroundStyle(Theme.red)
                        }
                    }
                    if let error = editor.captionError {
                        let message = error.localizedDescription
                        switch error as? Transcriber.Failure {
                        case .noCLI?: ErrorFix(message, fix: "Get Homebrew") { NSWorkspace.shared.open(URL(string: "https://brew.sh")!) }
                        case .noAudio? where source != .mix:
                            ErrorFix(message, fix: "All tracks") { source = .mix; editor.transcribeCaptions(input: .mix) }
                        case .noAudio?: ErrorFix(message)
                        case .noSpeech?: ErrorFix(message, fix: "Add caption") { focused = editor.addCaption() }
                        default: ErrorFix(message, fix: "Retry") { editor.transcribeCaptions(input: source) }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Lines · \(p.captions.count)").font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                        Spacer()
                        EditorButton(title: "Add at playhead") { focused = editor.addCaption() }
                    }
                    ForEach(p.captions) { line in
                        CaptionRow(line: line, focused: $focused)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Style").font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(CaptionStyle.allCases, id: \.self) { st in
                            StyleTile(style: st, selected: p.captionStyle == st) { editor.change { $0.captionStyle = st } }
                        }
                    }
                    EditorSegments(options: CaptionPosition.allCases.map { ($0, $0.title) },
                                    selection: Binding(get: { p.captionPosition }, set: { v in editor.change { $0.captionPosition = v } }))
                        .accessibilityLabel("Caption position")
                    HStack {
                        Text("Size").font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                        EditorSlider(value: Binding(get: { editor.project.captionSize }, set: { v in editor.change(key: "captionSize") { $0.captionSize = v } }),
                               in: 0.7...1.3)
                            .accessibilityLabel("Caption size")
                        Text("\(Int((p.captionSize * 100).rounded()))%").font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.slate)
                    }
                }

            }
            .padding(16)
        }
    }
}

/// One editable line. Typing edits a local draft so a trailing space survives until the next word.
private struct CaptionRow: View {
    @Environment(ProjectEditor.self) private var editor
    var line: CaptionLine
    var focused: FocusState<CaptionLine.ID?>.Binding
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button(Timecode.short(line.start)) { editor.selectCaption(line.id); editor.seek(line.start) }
                    .buttonStyle(.plain).font(Theme.Fonts.mono(11)).foregroundStyle(Theme.muted).frame(width: 34)
                    .accessibilityLabel("Jump to \(Timecode.short(line.start))").help("Jump to line")
                TextField("", text: $draft)
                    .editorInput().font(Theme.Fonts.body(12))
                    .accessibilityLabel("Caption line")
                    .focused(focused, equals: line.id)
                    .onSubmit { focused.wrappedValue = nil }
                    .onChange(of: draft) { _, v in
                        if v.split(whereSeparator: \.isWhitespace).joined(separator: " ") != line.text {
                            editor.editCaption(line.id, key: "text") { $0.retexted(v) }
                        }
                    }
                Button { editor.deleteCaption(line.id) } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted).iconLabel("Delete line")
            }
            if focused.wrappedValue == line.id || editor.selectedCaption == line.id {
                HStack {
                    EditorButton(title: "Start here") {
                        editor.editCaption(line.id) { $0.retimed(start: editor.time, end: max(editor.time + 0.1, $0.end)) }
                    }
                    EditorButton(title: "End here") {
                        editor.editCaption(line.id) { $0.retimed(start: $0.start, end: editor.time) }
                    }.disabled(editor.time <= line.start)
                    Text(String(format: "%.2fs", line.end - line.start)).font(Theme.Fonts.mono(11))
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { editor.selectCaption(line.id) }
        .onAppear { draft = line.text }
        .onChange(of: line.text) { _, t in if focused.wrappedValue != line.id { draft = t } }
        .onChange(of: focused.wrappedValue) { _, id in
            if id == line.id { editor.selectCaption(line.id) } else { draft = line.text }
        }
    }
}

/// Layout and level for the selected clip, or batch actions when multiple clips are selected.
private struct ClipInspector: View {
    @Environment(ProjectEditor.self) private var editor

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let c = editor.selected {
                ScrollView { controls(c).padding(16) }
            } else if editor.selection.count > 1 {
                VStack(alignment: .leading, spacing: 14) {
                    Text("\(editor.selection.count) selected")
                        .font(Theme.Fonts.medium(15)).foregroundStyle(Theme.slate)
                    HStack(spacing: 8) {
                        EditorButton(title: "Copy") { editor.copySelected() }
                        EditorButton(title: "Duplicate") { editor.duplicateSelected() }
                        EditorButton(title: "Delete", warning: true) { editor.deleteSelected() }
                    }
                    if editor.canPaste {
                        EditorButton(title: "Paste at playhead") { editor.paste() }
                    }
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
                EditorSegments(options: [(true, "Fill"), (false, "Picture in picture")],
                               selection: binding(c, \.fill, "fill"))
                    .accessibilityLabel("Layout")
                if !c.fill {
                    slider("Size", c, \.scale, 0.15...1)
                    slider("Horizontal", c, \.x, 0...1)
                    slider("Vertical", c, \.y, 0...1)
                    HStack(spacing: 6) {
                        Text("Corner").font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                        Spacer()
                        ForEach([("arrow.up.left", 0.0, 0.0), ("arrow.up.right", 1, 0), ("arrow.down.left", 0, 1), ("arrow.down.right", 1, 1)], id: \.0) { icon, cx, cy in
                            Button { corner(c, cx, cy) } label: { Image(systemName: icon).frame(width: 14, height: 16) }
                                .buttonStyle(EditorButtonStyle())
                                .iconLabel("\(cy == 0 ? "Top" : "Bottom") \(cx == 0 ? "left" : "right")")
                        }
                    }
                }
            }
            slider("Volume", c, \.volume, 0...1)
            HStack {
                Button("Split at Playhead") { editor.splitAtPlayhead() }
                Button("Delete", role: .destructive) { editor.deleteSelected() }
            }
            .buttonStyle(EditorButtonStyle())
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
            EditorSlider(value: binding(c, kp, label), in: range).accessibilityLabel(label)
        }
    }
}

// MARK: Timeline

private struct EditorTimeline: View {
    @Environment(ProjectEditor.self) private var editor
    @State private var marqueeStart: CGPoint?
    @State private var marqueeEnd: CGPoint?
    /// Live visual offset (dx, dTrack) while dragging a multi-clip selection.
    @State private var groupDrag: (dx: CGFloat, dTrack: Int) = (0, 0)

    private let laneH: CGFloat = 54, headerW: CGFloat = 148, rulerH: CGFloat = 28, capH: CGFloat = 34, fxH: CGFloat = 34

    private var marqueeRect: CGRect? {
        guard let a = marqueeStart, let b = marqueeEnd else { return nil }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    var body: some View {
        @Bindable var editor = editor
        let p = editor.project
        let zoom = CGFloat(editor.zoom)
        let width = max(1200, CGFloat(max(p.duration, 30) + 20) * zoom)
        let fxCount = p.fxTrackCount
        let fxTotalH = fxH * CGFloat(fxCount)
        let totalH = rulerH + capH + fxTotalH + laneH * CGFloat(p.tracks)

        VStack(alignment: .leading, spacing: 0) {
            toolbar
            if let saveError = editor.saveError {
                ErrorFix(saveError, fix: "Save As…") { editor.saveAs() }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Theme.surface2)
            }
            Divider().overlay(Theme.line)
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    // Left: clearly labelled, color-coded track headers anchored to the top.
                    VStack(spacing: 0) {
                        HStack {
                            Text("TRACKS").font(Theme.Fonts.mono(10, weight: .medium)).tracking(0.8).foregroundStyle(Theme.faint)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .frame(width: headerW, height: rulerH)
                        .background(Theme.surface2)

                        captionHeader
                        ForEach((0..<fxCount).reversed(), id: \.self) { t in fxHeader(t) }
                        ForEach((0..<p.tracks).reversed(), id: \.self) { t in trackHeader(t) }
                    }
                    .frame(width: headerW, alignment: .top)
                    .background(Theme.surface)
                    .overlay(alignment: .trailing) { Rectangle().fill(Theme.line2).frame(width: 1) }

                    // Right: scrollable time ruler + tracks + marquee selection + clips + playhead.
                    ScrollView(.horizontal) {
                        ZStack(alignment: .topLeading) {
                            VStack(spacing: 0) {
                                EditorRuler(zoom: Double(zoom))
                                    .frame(width: width, height: rulerH)
                                    .background(Theme.surface2)
                                    .contentShape(Rectangle())
                                    .gesture(DragGesture(minimumDistance: 0).onChanged {
                                        AppRouter.clearTextFocus()
                                        editor.seek(Double($0.location.x / zoom))
                                    })
                                VStack(spacing: 0) {
                                    Rectangle().fill(Theme.surface3).frame(width: width, height: capH)
                                        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                                        .contentShape(Rectangle())
                                        .onTapGesture(coordinateSpace: .local) { loc in
                                            AppRouter.clearTextFocus()
                                            editor.clearSelection()
                                            editor.seek(Double(loc.x / zoom))
                                        }
                                    ForEach((0..<fxCount).reversed(), id: \.self) { t in
                                        Rectangle().fill(t % 2 == 0 ? Theme.surface3 : Theme.surface)
                                            .frame(width: width, height: fxH)
                                            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                                            .contentShape(Rectangle())
                                            .onTapGesture(coordinateSpace: .local) { loc in
                                                AppRouter.clearTextFocus()
                                                editor.clearSelection()
                                                editor.seek(Double(loc.x / zoom))
                                            }
                                            .dropDestination(for: String.self) { items, loc in
                                                guard let raw = items.first, let fx = FX.fromDragPayload(raw) else { return false }
                                                editor.addFXClip(fx, at: Double(loc.x / zoom), track: t)
                                                return true
                                            }
                                    }
                                    VStack(spacing: 0) {
                                        ForEach((0..<p.tracks).reversed(), id: \.self) { t in lane(t, width: width, zoom: zoom) }
                                    }
                                }
                                .simultaneousGesture(marqueeGesture(zoom: zoom))
                            }
                            .overlay(alignment: .topLeading) {
                                // Subtle vertical time grid lines under the clips.
                                TimelineGrid(zoom: Double(zoom))
                                    .frame(width: width, height: totalH - rulerH)
                                    .offset(y: rulerH)
                                    .allowsHitTesting(false)
                            }

                            ForEach(p.captions) { line in
                                CaptionChip(line: line, zoom: zoom, height: capH - 8, groupDrag: $groupDrag).offset(y: rulerH + 4)
                            }
                            ForEach(p.fxClips) { item in
                                EditorFXChip(item: item, zoom: zoom, fxH: fxH, fxY: fxY, groupDrag: $groupDrag)
                            }
                            ForEach(p.clips) { c in
                                ClipBlock(clip: c, zoom: zoom, laneH: laneH, y: y, groupDrag: $groupDrag)
                            }
                            if let rect = marqueeRect {
                                Rectangle()
                                    .fill(Theme.accent.opacity(0.16))
                                    .overlay(Rectangle().strokeBorder(Theme.accent, lineWidth: 1.5))
                                    .frame(width: rect.width, height: rect.height)
                                    .offset(x: rect.minX, y: rect.minY)
                                    .allowsHitTesting(false)
                            }
                            // Playhead
                            TimelineCursor(time: { editor.time }, scale: zoom)
                                .frame(height: totalH, alignment: .top)
                                .allowsHitTesting(false)
                        }
                        .coordinateSpace(name: "editorTimeline")
                        .frame(width: width, height: totalH, alignment: .topLeading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.surface3)
        }
        .editorPanel()
    }

    private var toolbar: some View {
        @Bindable var editor = editor
        return HStack(spacing: 10) {
            Text(editor.name).truncationMode(.middle).font(Theme.Fonts.medium(12.5)).foregroundStyle(Theme.slate).lineLimit(1)
            Rectangle().fill(Theme.line2).frame(width: 1, height: 16)
            EditorButton(title: "+ Track") { editor.addTrack() }
                .accessibilityLabel("Add track")
                .help("Add overlay track")
            EditorButton(title: "Split") { editor.splitAtPlayhead() }
                .disabled(editor.project.clips.isEmpty)
                .help("Split at playhead (⌘K)")
            Rectangle().fill(Theme.line2).frame(width: 1, height: 16)

            if !editor.selection.isEmpty || editor.selectionCount > 1 {
                GlassChip("\(editor.selectionCount) selected", tone: .violet)
                if !editor.selection.isEmpty {
                    EditorButton(title: "Copy") { editor.copySelected() }.help("Copy clips (⌘C)")
                    EditorButton(title: "Duplicate") { editor.duplicateSelected() }.help("Duplicate clips (⌘D)")
                }
                EditorButton(title: "Delete", warning: true) { editor.deleteSelected() }.help("Delete (⌫)")
            } else if let fx = editor.selectedFXClip {
                GlassChip("FX\(fx.track + 1) · \(fx.fx.title)", tone: .amber)
                EditorButton(title: "Duplicate") { editor.duplicateFXClip(fx.id) }.help("Duplicate (⌘D)")
                EditorButton(title: "Delete", warning: true) { editor.deleteFXClip(fx.id) }.help("Delete (⌫)")
            } else if let cap = editor.selectedCaptionLine {
                GlassChip("Caption", tone: .violet)
                EditorButton(title: "Delete", warning: true) { editor.deleteCaption(cap.id) }.help("Delete (⌫)")
            }
            if editor.canPaste {
                EditorButton(title: "Paste") { editor.paste() }.help("Paste at playhead (⌘V)")
            }
            Spacer()
            Image(systemName: "minus.magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.muted).accessibilityHidden(true)
            EditorSlider(value: $editor.zoom, in: 8...240).frame(minWidth: 72, idealWidth: 110, maxWidth: 140).tint(Theme.accent).iconLabel("Zoom")
            Image(systemName: "plus.magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.muted).accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Theme.surface)
    }

    private var captionHeader: some View {
        HStack(spacing: 8) {
            Rectangle().fill(Theme.accent).frame(width: 3)
            Image(systemName: "captions.bubble").font(.system(size: 11)).foregroundStyle(Theme.accent)
            Text("T1").font(Theme.Fonts.mono(11.5, weight: .semibold)).foregroundStyle(Theme.slate)
            Text("Captions").font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.muted)
            Spacer(minLength: 0)
            Button { editor.addCaption() } label: { Image(systemName: "plus").font(.system(size: 10, weight: .semibold)) }
                .buttonStyle(.plain).foregroundStyle(Theme.accent).padding(.trailing, 10)
                .iconLabel("Add caption")
        }
        .frame(width: headerW, height: capH)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func trackHeader(_ t: Int) -> some View {
        let isMain = t == 0
        let count = editor.project.clips.filter { $0.track == t }.count
        let barColor = isMain ? Theme.violet : Theme.music
        return HStack(spacing: 8) {
            Rectangle().fill(barColor).frame(width: 3)
            Image(systemName: isMain ? "film" : "pip").font(.system(size: 11)).foregroundStyle(barColor)
            Text("V\(t + 1)").font(Theme.Fonts.mono(12, weight: .semibold)).foregroundStyle(Theme.slate)
            Text(isMain ? "Main" : "Overlay").font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.muted)
            Spacer(minLength: 0)
            if count > 0 {
                Text("\(count)").font(Theme.Fonts.mono(10.5)).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Rectangle().fill(Theme.surface2))
                    .padding(.trailing, 8)
            }
        }
        .frame(width: headerW, height: laneH)
        .accessibilityElement(children: .combine)
        .background(isMain ? Theme.surface2 : .clear)
        .overlay(alignment: .top) { Rectangle().fill(t == editor.project.tracks - 1 ? Theme.line2 : Theme.line).frame(height: 1) }
    }

    private func fxHeader(_ t: Int) -> some View {
        let count = editor.project.fxClips.filter { $0.track == t }.count
        return HStack(spacing: 8) {
            Rectangle().fill(Theme.amber).frame(width: 3)
            Image(systemName: "sparkles").font(.system(size: 11)).foregroundStyle(Theme.amber)
            Text("FX\(t + 1)").font(Theme.Fonts.mono(11.5, weight: .semibold)).foregroundStyle(Theme.slate)
            Text("Effects").font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.muted)
            Spacer(minLength: 0)
            if count > 0 {
                Text("\(count)").font(Theme.Fonts.mono(10.5)).foregroundStyle(Theme.muted)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Rectangle().fill(Theme.surface2))
                    .padding(.trailing, 8)
            }
        }
        .frame(width: headerW, height: fxH)
        .accessibilityElement(children: .combine)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func marqueeGesture(zoom: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                if marqueeStart == nil { AppRouter.clearTextFocus() }
                // Gesture coordinates are local to the lanes box, which starts under the ruler.
                let start = CGPoint(x: v.startLocation.x, y: v.startLocation.y + rulerH)
                let cur = CGPoint(x: max(0, v.location.x), y: max(rulerH, v.location.y + rulerH))
                marqueeStart = start
                marqueeEnd = cur
                let box = CGRect(x: min(start.x, cur.x), y: min(start.y, cur.y),
                                 width: abs(cur.x - start.x), height: abs(cur.y - start.y))
                // Frames mirror ClipBlock / EditorFXChip / CaptionChip layout.
                let p = editor.project
                editor.selection = Set(p.clips.filter {
                    box.intersects(CGRect(x: CGFloat($0.start) * zoom, y: y($0.track) + 5, width: max(10, CGFloat($0.length) * zoom), height: laneH - 10))
                }.map(\.id))
                editor.fxSelection = Set(p.fxClips.filter {
                    box.intersects(CGRect(x: CGFloat($0.start) * zoom, y: fxY($0.track) + 4, width: max(20, CGFloat($0.duration) * zoom), height: fxH - 8))
                }.map(\.id))
                editor.captionSelection = Set(p.captions.filter {
                    box.intersects(CGRect(x: CGFloat($0.start) * zoom, y: rulerH + 4, width: max(10, CGFloat($0.end - $0.start) * zoom), height: capH - 8))
                }.map(\.id))
            }
            .onEnded { _ in
                marqueeStart = nil
                marqueeEnd = nil
            }
    }

    private func fxY(_ track: Int) -> CGFloat {
        rulerH + capH + CGFloat(editor.project.fxTrackCount - 1 - track) * fxH
    }

    private func y(_ track: Int) -> CGFloat {
        rulerH + capH + fxH * CGFloat(editor.project.fxTrackCount) + CGFloat(editor.project.tracks - 1 - track) * laneH
    }

    private func lane(_ t: Int, width: CGFloat, zoom: CGFloat) -> some View {
        Rectangle()
            .fill(t == 0 ? Theme.surface2 : (t % 2 == 0 ? Theme.surface : Theme.surface3))
            .frame(width: width, height: laneH)
            .overlay(alignment: .top) { Rectangle().fill(t == editor.project.tracks - 1 ? Theme.line2 : Theme.line).frame(height: 1) }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { loc in
                AppRouter.clearTextFocus()
                editor.clearSelection()
                editor.seek(Double(loc.x / zoom))
            }
            .dropDestination(for: URL.self) { urls, loc in
                editor.add(urls, track: t, at: Double(loc.x / zoom))
                return true
            }
            .dropDestination(for: String.self) { items, loc in
                guard let raw = items.first, let fx = FX.fromDragPayload(raw) else { return false }
                editor.addFXClip(fx, at: Double(loc.x / zoom))
                return true
            }
            .contextMenu {
                if editor.canPaste { Button("Paste at Playhead") { editor.paste() } }
                Button("Import Media…") { editor.importFiles() }
                if !editor.project.clips.isEmpty {
                    Divider()
                    Button("Select All Clips") { editor.selectAll() }
                }
            }
    }
}

private struct TimelineGrid: View {
    var zoom: Double
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            let step = [0.5, 1, 2, 5, 10, 15, 30, 60].first { $0 * zoom >= 80 } ?? 120
            let line = Theme.resolve(Theme.line, for: scheme).opacity(0.45)
            var t = step
            while t * zoom <= size.width {
                ctx.fill(Path(CGRect(x: t * zoom, y: 0, width: 1, height: size.height)), with: .color(line))
                t += step
            }
        }
    }
}

/// A caption line on T1: click to jump there, drag to move it, right-click to delete. Text is edited in the Captions tab.
private struct CaptionChip: View {
    @Environment(ProjectEditor.self) private var editor
    var line: CaptionLine
    var zoom: CGFloat
    var height: CGFloat
    @Binding var groupDrag: (dx: CGFloat, dTrack: Int)
    @State private var dx: CGFloat = 0

    var body: some View {
        let live = editor.time >= line.start && editor.time < line.end
        let selected = editor.captionSelection.contains(line.id)
        let groupDX = selected ? groupDrag.dx : 0
        Text(line.text).font(Theme.Fonts.body(10.5)).foregroundStyle(Theme.slate).lineLimit(1)
            .padding(.horizontal, 4)
            .frame(width: max(10, CGFloat(line.end - line.start) * zoom), height: height, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 2).fill(selected ? Theme.accent.opacity(0.45) : (live ? Theme.accent.opacity(0.35) : Theme.accentTint)))
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.accent.opacity(selected ? 1 : 0.45), lineWidth: selected ? 1.5 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .offset(x: max(0, CGFloat(line.start) * zoom + dx + groupDX))
            .onTapGesture {
                AppRouter.clearTextFocus()
                editor.selectCaption(line.id)
                editor.seek(line.start)
            }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("editorTimeline"))
                .onChanged {
                    if !editor.captionSelection.contains(line.id) { editor.selectCaption(line.id) }
                    if editor.selectionCount > 1 { groupDrag = ($0.translation.width, 0); return }
                    dx = max($0.translation.width, -CGFloat(line.start) * zoom)
                }
                .onEnded { _ in
                    if groupDrag.dx != 0 {
                        let dt = Double(groupDrag.dx / zoom)
                        groupDrag = (0, 0)
                        return editor.moveSelected(by: dt, trackDelta: 0)
                    }
                    let shift = Double(dx / zoom)
                    dx = 0
                    editor.editCaption(line.id) { $0.retimed(start: $0.start + shift, end: $0.end + shift) }
                })
            .contextMenu { Button("Delete Caption", role: .destructive) { editor.deleteCaption(line.id) } }
            .help(line.text)
            .accessibilityLabel("Caption: \(line.text), \(Timecode.short(line.start))–\(Timecode.short(line.end))")
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { editor.selectCaption(line.id); editor.seek(line.start) }
    }
}

/// One timed FX span on the Editor FX lanes: click to select, drag body to move across time or FX layers, drag edges to resize.
private struct EditorFXChip: View {
    @Environment(ProjectEditor.self) private var editor
    var item: FXClip
    var zoom: CGFloat
    var fxH: CGFloat
    var fxY: (Int) -> CGFloat
    @Binding var groupDrag: (dx: CGFloat, dTrack: Int)
    @State private var ghost: FXClip?

    private enum Part { case left, body, right }

    var body: some View {
        let f = ghost ?? item
        let live = editor.time >= f.start && editor.time < f.end
        let selected = editor.fxSelection.contains(item.id)
        let groupDX = selected ? groupDrag.dx : 0
        let shownY = fxY(min(f.track, max(0, editor.project.fxTrackCount - 1))) + 4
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
                editor.selectFX(item.id)
                editor.seek(f.start)
            }
            .onHover { $0 ? NSCursor.openHand.push() : NSCursor.pop() }
            edge(.right)
        }
        .frame(width: max(20, CGFloat(f.duration) * zoom), height: fxH - 8)
        .background(RoundedRectangle(cornerRadius: 2).fill(Theme.amber.opacity(selected ? 0.58 : (live ? 0.45 : 0.28))))
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(selected ? Theme.slate : Theme.amber.opacity(live ? 1 : 0.7), lineWidth: selected ? 1.5 : 1))
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .offset(x: max(0, CGFloat(f.start) * zoom + groupDX), y: shownY)
        .contextMenu {
            Button("Duplicate") { editor.duplicateFXClip(item.id) }
            Divider()
            Button("Delete FX", role: .destructive) { editor.deleteFXClip(item.id) }
        }
        .help("FX\(f.track + 1) · \(item.fx.title) (\(Timecode.short(f.start))–\(Timecode.short(f.end)))")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.fx.title) effect on FX\(f.track + 1), \(Timecode.short(f.start))–\(Timecode.short(f.end))")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { editor.selectFX(item.id); editor.seek(f.start) }
    }

    private func edge(_ part: Part) -> some View {
        Rectangle().fill(Theme.amber.opacity(0.85)).frame(width: 5)
            .contentShape(Rectangle().inset(by: -2))
            .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .highPriorityGesture(drag(part))
    }

    private func drag(_ part: Part) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("editorTimeline"))
            .onChanged { v in
                if ghost == nil { AppRouter.clearTextFocus() }
                if !editor.fxSelection.contains(item.id) { editor.selectFX(item.id) }
                if part == .body, editor.selectionCount > 1 { groupDrag = (v.translation.width, 0); return }
                let dt = Double(v.translation.width / zoom)
                switch part {
                case .body:
                    let s = max(0, item.start + dt)
                    var moved = item.retimed(start: s, end: s + item.duration)
                    let dTrack = -Int((v.translation.height / fxH).rounded())
                    moved.track = max(0, min(max(0, editor.project.fxTrackCount - 1), item.track + dTrack))
                    ghost = moved
                case .left:
                    let s = min(max(0, item.start + dt), item.end - 0.15)
                    ghost = item.retimed(start: s, end: item.end)
                case .right:
                    let e = max(item.start + 0.15, item.end + dt)
                    ghost = item.retimed(start: item.start, end: e)
                }
            }
            .onEnded { _ in
                if part == .body, groupDrag.dx != 0 {
                    let dt = Double(groupDrag.dx / zoom)
                    groupDrag = (0, 0)
                    return editor.moveSelected(by: dt, trackDelta: 0)
                }
                if let g = ghost { editor.updateFXClip(item.id) { $0 = g } }
                ghost = nil
            }
    }
}

/// One clip on the timeline: click (or ⌘/⇧-click) to select, drag to move (group-moves when multi-selected), drag edges to trim.
private struct ClipBlock: View {
    @Environment(ProjectEditor.self) private var editor
    var clip: TrackClip
    var zoom: CGFloat
    var laneH: CGFloat
    var y: (Int) -> CGFloat
    @Binding var groupDrag: (dx: CGFloat, dTrack: Int)
    /// Single-clip drag ghost; committed (or rejected on overlap) on release.
    @State private var ghost: TrackClip?

    private enum Part { case left, body, right }

    private func clipTint(_ clip: TrackClip) -> Color {
        switch clip.labelColor {
        case "violet": Theme.violet
        case "mint": Theme.mint
        case "amber": Theme.amber
        case "coral": Theme.coral300
        default: clip.hasVideo ? (clip.track == 0 ? Theme.violet : Theme.music) : Theme.amber
        }
    }

    var body: some View {
        let c = ghost ?? clip
        let selected = editor.selection.contains(clip.id)
        let isGroupMoving = selected && editor.selectionCount > 1 && (groupDrag.dx != 0 || groupDrag.dTrack != 0)
        let tint = clipTint(clip)
        let offline = editor.missing.contains(clip.path)
        let shownTrack = isGroupMoving ? min(max(0, c.track + groupDrag.dTrack), editor.project.tracks - 1) : c.track
        let shownX = max(0, CGFloat(c.start) * zoom + (isGroupMoving ? groupDrag.dx : 0))

        HStack(spacing: 0) {
            edge(.left)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: offline ? "exclamationmark.triangle.fill" : clip.freeze ? "snowflake" : (clip.hasVideo ? (clip.fill ? "film" : "pip") : "waveform"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(offline ? Theme.red : Theme.slate)
                    Text(clip.name).font(Theme.Fonts.medium(11.5)).strikethrough(!clip.enabled).lineLimit(1)
                }
                HStack(spacing: 5) {
                    Text(Timecode.short(c.length)).font(Theme.Fonts.mono(10)).foregroundStyle(Theme.slate.opacity(0.75))
                    if offline {
                        Text("OFFLINE").font(Theme.Fonts.mono(9, weight: .semibold)).foregroundStyle(Color(red: 1, green: 0.55, blue: 0.55))
                            .padding(.horizontal, 4).padding(.vertical, 1).background(RoundedRectangle(cornerRadius: 2).fill(.black.opacity(0.78)))
                    } else if clip.freeze {
                        Text("HOLD").font(Theme.Fonts.mono(9, weight: .semibold)).foregroundStyle(Color(red: 1, green: 0.82, blue: 0.35))
                            .padding(.horizontal, 4).padding(.vertical, 1).background(RoundedRectangle(cornerRadius: 2).fill(.black.opacity(0.78)))
                    } else if abs(clip.speed - 1.0) > 0.01 {
                        Text(String(format: "%.2g×", clip.speed)).font(Theme.Fonts.mono(9, weight: .semibold)).foregroundStyle(Color(red: 0.55, green: 0.82, blue: 1))
                            .padding(.horizontal, 4).padding(.vertical, 1).background(RoundedRectangle(cornerRadius: 2).fill(.black.opacity(0.78)))
                    }
                    if clip.volume <= 0.001 && !clip.freeze {
                        Image(systemName: "speaker.slash.fill").font(.system(size: 8.5)).foregroundStyle(Theme.muted)
                    }
                }
            }
            .foregroundStyle(Theme.slate)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .highPriorityGesture(drag(.body))
            .onHover { $0 ? NSCursor.openHand.push() : NSCursor.pop() }
            edge(.right)
        }
        .frame(width: max(16, CGFloat(c.length) * zoom), height: laneH - 10)
        .background(RoundedRectangle(cornerRadius: 2).fill(tint.opacity(selected ? 0.55 : 0.28)))
        .overlay(RoundedRectangle(cornerRadius: 2)
            .strokeBorder(selected ? Theme.accent : offline ? Theme.red : tint.opacity(0.65), lineWidth: selected || offline ? 2 : 1))
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .opacity(!clip.enabled ? 0.35 : (ghost == nil && !isGroupMoving ? 1 : 0.85))
        .offset(x: shownX, y: y(shownTrack) + 5)
        .onTapGesture {
            AppRouter.clearTextFocus()
            let flags = NSEvent.modifierFlags
            editor.select(clip.id, toggle: flags.contains(.command) || flags.contains(.shift))
        }
        .contextMenu {
            if offline {
                Button("Relink…") { editor.relink(clip.path) }
                Divider()
            }
            Button("Cut") { ensureSelected(); editor.cutSelected() }
            Button("Copy") { ensureSelected(); editor.copySelected() }
            Button("Paste at Playhead") { editor.paste() }.disabled(!editor.canPaste)
            Button("Duplicate") { ensureSelected(); editor.duplicateSelected() }
            Divider()
            Button("Split at Playhead") { ensureSelected(); editor.splitAtPlayhead() }
            if clip.hasVideo {
                Button("Freeze Frame (2s)") { editor.freezeFrame(clip.id) }
                Button("Detach Audio") { editor.detachAudio(clip.id) }
            }
            Button("Replace Clip…") { editor.replaceClip(clip.id) }
            Divider()
            Button(clip.enabled ? "Disable Clip" : "Enable Clip") { ensureSelected(); editor.toggleEnabledSelected() }
            Button(clip.volume > 0.001 ? "Mute Audio" : "Unmute Audio") { ensureSelected(); editor.toggleMuteSelected() }
            if clip.hasVideo {
                Button(clip.fill ? "Picture in Picture" : "Fill Frame") { editor.update(clip.id) { $0.fill.toggle() } }
            }
            Menu("Speed") {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { sp in
                    Button(sp == 1.0 ? "1× (Normal)" : String(format: "%.2g×", sp)) {
                        ensureSelected(); editor.setSpeedSelected(sp)
                    }
                }
            }
            Menu("Fade") {
                Button("Fade In: Off") { ensureSelected(); editor.setFadeSelected(in: 0) }
                Button("Fade In: 0.25s") { ensureSelected(); editor.setFadeSelected(in: 0.25) }
                Button("Fade In: 0.5s") { ensureSelected(); editor.setFadeSelected(in: 0.5) }
                Divider()
                Button("Fade Out: Off") { ensureSelected(); editor.setFadeSelected(out: 0) }
                Button("Fade Out: 0.25s") { ensureSelected(); editor.setFadeSelected(out: 0.25) }
                Button("Fade Out: 0.5s") { ensureSelected(); editor.setFadeSelected(out: 0.5) }
            }
            Menu("Move to Track") {
                ForEach(0..<editor.project.tracks, id: \.self) { t in
                    Button(t == 0 ? "V1 (Main)" : "V\(t + 1) (Overlay)") {
                        ensureSelected(); editor.moveSelectedToTrack(t)
                    }
                }
            }
            Menu("Label Color") {
                Button("Default") { ensureSelected(); editor.setLabelColorSelected(nil) }
                Button("Violet") { ensureSelected(); editor.setLabelColorSelected("violet") }
                Button("Mint") { ensureSelected(); editor.setLabelColorSelected("mint") }
                Button("Amber") { ensureSelected(); editor.setLabelColorSelected("amber") }
                Button("Coral") { ensureSelected(); editor.setLabelColorSelected("coral") }
            }
            Button("Reset All Settings") { ensureSelected(); editor.resetSelected() }
            Divider()
            Button("Export This Clip") { editor.exportSelectedClip(clip.id) }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: clip.path)]) }
            Divider()
            Button("Ripple Delete", role: .destructive) { ensureSelected(); editor.rippleDeleteSelected() }
            Button("Delete", role: .destructive) { ensureSelected(); editor.deleteSelected() }
        }
        .help("\(clip.name) (\(Timecode.short(clip.length)))")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(clip.name), V\(clip.track + 1), \(Timecode.short(clip.start))–\(Timecode.short(clip.end))")
        .accessibilityValue(clip.enabled ? "" : "Disabled")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { editor.select(clip.id) }
    }

    private func ensureSelected() {
        if !editor.selection.contains(clip.id) { editor.select(clip.id) }
    }

    private func edge(_ part: Part) -> some View {
        Rectangle().fill(Theme.accent.opacity(0.65)).frame(width: 5)
            .contentShape(Rectangle().inset(by: -2))
            .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .highPriorityGesture(drag(part))
    }

    /// Nearest snap point within 8 pt of `t`.
    private func snap(_ t: Double, _ points: [Double]) -> Double? {
        points.filter { abs($0 - t) * Double(zoom) < 8 }.min { abs($0 - t) < abs($1 - t) }
    }

    private func drag(_ part: Part) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("editorTimeline"))
            .onChanged { v in
                if ghost == nil { AppRouter.clearTextFocus() }
                if !editor.selection.contains(clip.id) { editor.select(clip.id) }
                // Multi-clip group drag on body: move all selected clips together.
                if part == .body, editor.selectionCount > 1 {
                    let dTrack = -Int((v.translation.height / laneH).rounded())
                    groupDrag = (v.translation.width, dTrack)
                    return
                }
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
                    if clip.freeze {
                        let start = min(max(snap(clip.start + dt, points) ?? clip.start + dt, 0), clip.end - 0.1)
                        g.start = start
                        g.length = clip.end - start
                    } else {
                        let spd = max(0.1, clip.speed)
                        var start = snap(clip.start + dt, points) ?? clip.start + dt
                        start = min(max(start, clip.start - clip.sourceIn / spd, 0), clip.end - 0.1)
                        g.start = start
                        g.sourceIn = clip.sourceIn + (start - clip.start) * spd
                        g.length = clip.end - start
                    }
                case .right:
                    let end = snap(clip.end + dt, points) ?? clip.end + dt
                    if clip.freeze {
                        g.length = max(end - clip.start, 0.1)
                    } else {
                        let spd = max(0.1, clip.speed)
                        g.length = min(max(end - clip.start, 0.1), max(0.1, (clip.sourceDuration - clip.sourceIn) / spd))
                    }
                }
                ghost = g
            }
            .onEnded { _ in
                if part == .body, editor.selectionCount > 1 {
                    let dt = Double(groupDrag.dx / zoom)
                    let dTrack = groupDrag.dTrack
                    groupDrag = (0, 0)
                    if dt != 0 || dTrack != 0 { editor.moveSelected(by: dt, trackDelta: dTrack) }
                    return
                }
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
