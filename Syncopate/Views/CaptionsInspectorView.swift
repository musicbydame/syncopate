import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Captions tab: transcribe, pick a style, place it, edit or add lines.
struct CaptionsInspectorView: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    @AppStorage(Prefs.whisperModel) private var modelID = Transcriber.models[0].id
    var clip: Clip

    @State private var job: Task<Void, Never>?
    @State private var isolateToken: UUID?
    @State private var hasDemucs = false
    private var run: DropQueue.CaptionRun? { queue.captionRuns[clip.id] }
    private var busy: Bool { job != nil || run != nil || isolating }
    @State private var isolating = false
    @State private var isolatedMethod: String?
    @State private var error: ErrorFix?
    @State private var stemTargeted = false
    @State private var lyrics: String?
    @State private var lyricsInput = ""
    @FocusState private var focused: CaptionLine.ID?
    @FocusState private var lyricsFocused: Bool

    private var edit: ClipEdit { clip.edit }
    private var model: Transcriber.Model { Transcriber.model(modelID) }
    private var engine: String { if #available(macOS 26, *) { "Apple speech" } else { "Whisper \(model.title)" } }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            sourceCard
            linesGroup
            lyricsCard
            styleGroup
            layoutGroup
        }
        .onAppear { hasDemucs = VocalIsolator.demucsCLI != nil }
        .onChange(of: clip.id) { _, _ in job?.cancel(); job = nil; isolateToken = nil; isolating = false; isolatedMethod = nil; error = nil; lyricsInput = "" }
        .onChange(of: lyricsKey, initial: true) { _, k in lyrics = (UserDefaults.standard.dictionary(forKey: Prefs.lyrics) as? [String: String])?[k] }
    }

    // MARK: Source + transcribe

    private var sourceCard: some View {
        let src = Transcriber.source(for: clip)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
            Text("Listen to").font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
            EditorPicker(label: "Listen to", title: ["automatic": "Automatic", "camera": "Camera mic", "music": "Music file", "stem": "Vocal stem"][edit.captionSource.rawValue] ?? "", selection: Binding(get: { edit.captionSource }, set: { v in
                error = nil
                queue.captionErrors[clip.id] = nil
                queue.updateEdit(clip.id) { $0.captionSource = v }
            })) {
                Text("Automatic").tag(ClipEdit.CaptionSource.automatic)
                Text("Camera mic").tag(ClipEdit.CaptionSource.camera)
                Text("Music file").tag(ClipEdit.CaptionSource.music).disabled(!clip.isLinked)
                Text("Vocal stem").tag(ClipEdit.CaptionSource.stem).disabled(edit.vocalPath == nil)
            }
            .disabled(busy)
            }
            HStack(spacing: 10) {
                Image(systemName: "captions.bubble").foregroundStyle(edit.captions.isEmpty ? Theme.muted : Theme.music)
                VStack(alignment: .leading, spacing: 3) {
                    Text(src.url.lastPathComponent)
                        .font(Theme.Fonts.medium(13.5)).foregroundStyle(Theme.slate)
                        .lineLimit(1).truncationMode(.middle)
                    Text("\(src.label) · \(engine)")
                        .font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 4)
                EditorButton(title: busy ? "Cancel" : edit.captions.isEmpty ? "Transcribe" : "Redo",
                               warning: busy) { busy ? cancel() : transcribe() }
            }
            if busy {
                VStack(alignment: .leading, spacing: 6) {
                    GlassBar(fraction: run?.progress ?? 0, tone: .violet, height: 6)
                    Text(isolating ? "Isolating vocals…" : (run?.label ?? "Reading lyrics from Genius…")).font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.muted)
                }
                .transition(.opacity)
            }
            if queue.failedLinks.contains(clip.id) {
                ErrorFix("Couldn’t read that audio file.", fix: "Choose file…") { queue.pickMaster(for: clip.id) }
            }
            if let error { error }
            else if let issue = queue.captionErrors[clip.id] { failed(issue) }
            HStack(spacing: 6) {
                if !clip.isLinked { EditorButton(title: "Link music…") { queue.pickMaster(for: clip.id) } }
                Spacer()
                if edit.vocalPath != nil {
                    if let method = isolatedMethod {
                        Text(method).font(Theme.Fonts.mono(10.5)).foregroundStyle(Theme.mint)
                    }
                    EditorButton(title: "Remove stem") {
                        isolatedMethod = nil
                        queue.updateEdit(clip.id) {
                            $0.vocalPath = nil
                            if $0.captionSource == .stem { $0.captionSource = .automatic }
                        }
                    }
                } else {
                    EditorButton(title: "Isolate Vocals", systemImage: "waveform.and.mic") { isolateVocals() }
                        .disabled(!clip.isLinked)
                        .help(hasDemucs
                              ? "Isolates vocals locally using Demucs AI (with instant vDSP fallback)"
                              : "Isolates center vocals locally using built-in vDSP Center-Vocal Focus")
                    EditorButton(title: "Stem…") { pickStem() }.disabled(!clip.isLinked)
                }
            }.disabled(busy)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 2).fill(stemTargeted ? Theme.accentTint : Theme.surface2))
        .overlay(RoundedRectangle(cornerRadius: 2)
            .strokeBorder(stemTargeted ? Theme.accent : Theme.line, style: StrokeStyle(lineWidth: 1, dash: stemTargeted ? [4, 3] : [])))
        .dropDestination(for: URL.self) { urls, _ in
            guard !busy, clip.isLinked, let url = urls.first(where: { AudioSyncEngine.audioExtensions.contains($0.pathExtension.lowercased()) }) else { return false }
            queue.updateEdit(clip.id) { $0.vocalPath = url.path; $0.captionSource = .stem }
            return true
        } isTargeted: { t in withAnimation(Theme.Motion.micro) { stemTargeted = t } }
        .animation(Theme.Motion.short, value: busy)
        .help(clip.isLinked ? "A vocal stem bounced from the same session lines up with the audio file." : "Link an audio file first: the stem is placed at its offset.")
    }

    // MARK: Lyrics

    private var lyricsKey: String { Transcriber.source(for: clip).lyricsKey }
    private var songTitle: String { URL(fileURLWithPath: lyricsKey).deletingPathExtension().lastPathComponent }

    private var lyricsCard: some View {
        let lines = lyrics.map { Lyrics.words($0) } ?? []
        let firstLine = lines.prefix { $0.line == lines.first?.line }.map(\.text).joined(separator: " ")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "music.note.list").foregroundStyle(lyrics == nil ? Theme.muted : Theme.music)
                VStack(alignment: .leading, spacing: 3) {
                    Text(lyrics == nil ? "No lyrics linked" : "Lyrics linked · \(Set(lines.map(\.line)).count) lines")
                        .font(Theme.Fonts.medium(13.5)).foregroundStyle(Theme.slate)
                    if lyrics != nil {
                        Text("“\(firstLine)…”")
                            .font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.tail)
                    }
                }
                Spacer(minLength: 4)
                if lyrics != nil { EditorButton(title: "Remove") { setLyrics(nil) } }
            }
            HStack(spacing: 6) {
                TextField("Genius link or lyrics", text: $lyricsInput, axis: .vertical)
                    .editorInput().lineLimit(1...4)
                    .font(Theme.Fonts.body(12))
                    .focused($lyricsFocused)
                    .onSubmit { linkLyrics() }
                EditorButton(title: "Link") { linkLyrics() }
                    .disabled(busy || lyricsInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack {
                Spacer()
                EditorButton(title: "Find on Genius") { findOnGenius() }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 2).fill(Theme.surface2))
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.line))
    }

    private func setLyrics(_ text: String?) {
        var all = UserDefaults.standard.dictionary(forKey: Prefs.lyrics) as? [String: String] ?? [:]
        all[lyricsKey] = text
        UserDefaults.standard.set(all, forKey: Prefs.lyrics)
        lyrics = text
    }

    /// A Genius link is fetched; anything else of a few words is taken as the lyrics. Then captions are redone with them.
    private func linkLyrics() {
        error = nil
        guard !busy else { return }
        let s = lyricsInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        if Genius.isLink(s) {
            job?.cancel()
            let key = lyricsKey
            let original = clip
            job = Task {
                defer { if !Task.isCancelled { job = nil } }
                do {
                    let text = try await Genius.lyrics(s)
                    guard !Task.isCancelled else { return }
                    setLyrics(text, for: key)
                    lyricsInput = ""
                    lyricsFocused = false
                    guard let current = queue.clips.first(where: { $0.id == original.id }),
                          current.edit.captions == original.edit.captions,
                          Transcriber.source(for: current) == Transcriber.source(for: original) else {
                        self.error = failed(Transcriber.Failure.changed)
                        return
                    }
                    transcribe()
                } catch is CancellationError {
                } catch {
                    guard !Task.isCancelled else { return }
                    if case Genius.Failure.noLyrics = error, let url = Genius.normalizedURL(s) {
                        self.error = ErrorFix(error.localizedDescription, fix: "Open page") { NSWorkspace.shared.open(url) }
                    } else {
                        self.error = ErrorFix(error.localizedDescription, fix: "Retry") { linkLyrics() }
                    }
                }
            }
        } else if s.lowercased().hasPrefix("http://") || s.lowercased().hasPrefix("https://") {
            error = ErrorFix("Not a Genius link.", fix: "Find on Genius") { findOnGenius() }
        } else if Lyrics.words(s).count >= 4 {
            setLyrics(s)
            lyricsInput = ""
            lyricsFocused = false
            transcribe()
        } else {
            error = ErrorFix("Too short for lyrics.", fix: "Find on Genius") { findOnGenius() }
        }
    }

    private func findOnGenius() { NSWorkspace.shared.open(Genius.searchURL(songTitle)) }

    private func setLyrics(_ text: String?, for key: String) {
        var all = UserDefaults.standard.dictionary(forKey: Prefs.lyrics) as? [String: String] ?? [:]
        all[key] = text
        UserDefaults.standard.set(all, forKey: Prefs.lyrics)
        if key == lyricsKey { lyrics = text }
    }

    private func transcribe() {
        error = nil
        queue.autoTranscribe(clip.id)
    }

    private func failed(_ e: Error) -> ErrorFix {
        let message = e.localizedDescription
        switch e as? Transcriber.Failure {
        case .lyricsMismatch?: return ErrorFix(message, fix: "Remove lyrics") { setLyrics(nil); queue.captionErrors[clip.id] = nil }
        case .noCLI?: return ErrorFix(message, fix: "Get Homebrew") { NSWorkspace.shared.open(URL(string: "https://brew.sh")!) }
        case .noAudio?: return clip.isLinked ? ErrorFix(message) : ErrorFix(message, fix: "Choose audio file…") { queue.pickMaster(for: clip.id) }
        case .noSpeech?: return ErrorFix(message, fix: "Add line") { addLine() }
        default: return ErrorFix(message, fix: "Retry") { transcribe() }
        }
    }

    private func cancel() { job?.cancel(); job = nil; isolateToken = nil; isolating = false; queue.cancelCaptions(clip.id) }

    private func isolateVocals() {
        guard let masterPath = clip.analysis?.masterPath else { return }
        let masterURL = URL(fileURLWithPath: masterPath)
        let clipID = clip.id
        let winStart = (clip.analysis?.offset ?? 0) + clip.edit.nudge
        let winDur = clip.duration ?? 30
        let token = UUID()
        error = nil
        isolating = true
        isolateToken = token
        job?.cancel()
        job = Task {
            defer {
                if isolateToken == token {
                    isolating = false
                    job = nil
                    isolateToken = nil
                }
            }
            do {
                let res = try await VocalIsolator.isolateToCache(from: masterURL, targetWindow: (start: winStart, duration: winDur))
                guard !Task.isCancelled, isolateToken == token else { return }
                isolatedMethod = res.method.rawValue
                queue.updateEdit(clipID) {
                    $0.vocalPath = res.url.path
                    $0.captionSource = .stem
                }
                queue.autoTranscribe(clipID)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, isolateToken == token else { return }
                self.error = ErrorFix(error.localizedDescription, fix: "Retry") { isolateVocals() }
            }
        }
    }

    private func pickStem() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.prompt = "Use Stem"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        queue.updateEdit(clip.id) { $0.vocalPath = url.path; $0.captionSource = .stem }
    }

    // MARK: Style

    private var styleGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            label("Style")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(CaptionStyle.allCases, id: \.self) { st in
                    StyleTile(style: st, selected: edit.captionStyle == st) {
                        withAnimation(Theme.Motion.short) { queue.updateEdit(clip.id) { $0.captionStyle = st } }
                    }
                }
            }
        }
    }

    // MARK: Layout

    private var layoutGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                label("Position")
                Spacer()
                EditorSegments(options: CaptionPosition.allCases.map { ($0, $0.title) }, selection: Binding(
                    get: { edit.captionPosition }, set: { v in queue.updateEdit(clip.id) { $0.captionPosition = v } }))
                    .accessibilityLabel("Caption position")
            }
            HStack(spacing: 10) {
                label("Size")
                EditorSlider(value: Binding(get: { edit.captionSize }, set: { v in queue.updateEdit(clip.id, persist: false) { $0.captionSize = v } }),
                       in: 0.7...1.3) { editing in if !editing { queue.updateEdit(clip.id) { _ in } } }
                    .tint(Theme.accent)
                    .accessibilityLabel("Caption size")
                Text("\(Int((edit.captionSize * 100).rounded()))%")
                    .font(Theme.Fonts.mono(12.5)).foregroundStyle(Theme.muted).frame(width: 40, alignment: .trailing)
            }
        }
    }

    // MARK: Lines

    private var linesGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                label(edit.captions.isEmpty ? "Lines" : "Lines · \(edit.captions.count)")
                Spacer()
                EditorButton(title: "Add at playhead") { addLine() }
            }
            ForEach(edit.captions) { line in LineRow(line: line, focused: $focused, replace: replace, remove: remove) }
        }
        .animation(Theme.Motion.short, value: edit.captions.map(\.id))
    }

    private func replace(_ line: CaptionLine) {
        queue.updateEdit(clip.id) { e in
            guard let i = e.captions.firstIndex(where: { $0.id == line.id }) else { return }
            e.captions[i] = line
            e.captions = Captions.normalized(e.captions)
        }
    }

    private func remove(_ line: CaptionLine) {
        queue.updateEdit(clip.id) { $0.captions.removeAll { $0.id == line.id } }
        if queue.selectedCaption == line.id { queue.selectCaption(nil) }
    }

    private func addLine() {
        error = nil
        queue.captionErrors[clip.id] = nil
        let line = Captions.manual("NEW LINE", at: playback.time)
        queue.updateEdit(clip.id) { $0.captions = Captions.normalized($0.captions + [line]) }
        focused = line.id
    }

    private func label(_ s: String) -> some View {
        Text(s).font(Theme.Fonts.body(13)).foregroundStyle(Theme.muted)
    }
}

/// A style swatch that plays its own animation on a sample line while hovered or selected.
struct StyleTile: View {
    var style: CaptionStyle
    var selected: Bool
    var action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let sample = CaptionLine(words: [
        CaptionWord(text: "Lights", start: 0.15, end: 0.55),
        CaptionWord(text: "down", start: 0.55, end: 0.95),
        CaptionWord(text: "low", start: 0.95, end: 1.6),
    ])

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Color.black
                    if !reduceMotion && hovering {
                        SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                            let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6)
                            preview(t)
                        }
                    } else {
                        preview(1.5)  // resting frame: the whole line on screen
                    }
                }
                .frame(height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 2))
                .overlay(RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: selected ? 1.5 : 1))
                Text(style.title).font(Theme.Fonts.body(11.5)).foregroundStyle(selected ? Theme.slate : Theme.muted)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(style.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .onHover { h in withAnimation(Theme.Motion.micro) { hovering = h } }
        .help(style.blurb)
    }

    private func preview(_ t: Double) -> some View {
        // The tile is a 9:16 crop window: render at a phone-ish width and centre the caption band.
        CaptionOverlay(lines: [Self.sample], style: style, position: .middle, size: 0.95, time: t)
            .frame(width: 260, height: 462)
            .scaleEffect(0.36)
            .frame(width: 260 * 0.36, height: 46)  // scaleEffect keeps the 260 pt layout width, which overflowed the grid cell
    }
}

/// Its own view so only the rows, not the whole Captions tab, redraw with the playhead.
private struct LineRow: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    var line: CaptionLine
    var focused: FocusState<CaptionLine.ID?>.Binding
    var replace: (CaptionLine) -> Void
    var remove: (CaptionLine) -> Void

    var body: some View {
        let live = playback.time >= line.start && playback.time < line.end
        let open = focused.wrappedValue == line.id || queue.selectedCaption == line.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button { queue.selectCaption(line.id); playback.seek(line.start) } label: {
                    Text(String(format: "%.2f", line.start)).font(Theme.Fonts.mono(11.5, weight: .medium))
                        .foregroundStyle(live ? Theme.accent : Theme.muted).frame(width: 40, alignment: .leading)
                }
                .buttonStyle(.plain).accessibilityLabel(String(format: "Jump to %.2f s", line.start)).help("Jump to line")
                LineField(line: line, focused: focused) { replace($0) }
                Button { remove(line) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.faint).iconLabel("Delete line")
            }
            if open {
                HStack(spacing: 6) {
                    EditorButton(title: "Start here") { replace(line.retimed(start: playback.time, end: max(playback.time + 0.1, line.end))) }
                    EditorButton(title: "End here") { replace(line.retimed(start: line.start, end: playback.time)) }
                        .disabled(playback.time <= line.start)
                    Spacer()
                    Text(String(format: "%.2fs", line.end - line.start)).font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.faint)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 2).fill(live || open ? Theme.surface2 : .clear))
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(open ? Theme.line2 : Theme.line.opacity(live ? 1 : 0)))
        .contentShape(Rectangle())
        .onTapGesture { queue.selectCaption(line.id) }
        .onChange(of: focused.wrappedValue) { _, id in if id == line.id { queue.selectCaption(line.id) } }
        .animation(Theme.Motion.micro, value: live)
        .animation(Theme.Motion.short, value: open)
    }
}

/// Keeps its own draft so spaces typed between words survive; the line updates live from the draft.
private struct LineField: View {
    var line: CaptionLine
    var focused: FocusState<CaptionLine.ID?>.Binding
    var commit: (CaptionLine) -> Void
    @State private var draft = ""

    var body: some View {
        TextField("", text: $draft)
            .textFieldStyle(.plain)
            .font(Theme.Fonts.medium(13)).foregroundStyle(Theme.slate)
            .accessibilityLabel("Caption line")
            .focused(focused, equals: line.id)
            .onSubmit { focused.wrappedValue = nil }
            .onAppear { draft = line.text }
            .onChange(of: draft) { _, v in
                if v.split(whereSeparator: \.isWhitespace).joined(separator: " ") != line.text { commit(line.retexted(v)) }
            }
            .onChange(of: focused.wrappedValue) { _, id in if id != line.id { draft = line.text } }
            .onChange(of: line.text) { _, v in if focused.wrappedValue != line.id { draft = v } }
    }
}
