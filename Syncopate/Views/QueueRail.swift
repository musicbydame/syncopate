import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Left zone: the Drop Queue as a 2-column media grid with status labels.
struct QueueRail: View {
    @Environment(DropQueue.self) private var queue
    @Environment(ProjectEditor.self) private var editor
    @Environment(AppRouter.self) private var router
    @AppStorage(Prefs.watchFolder) private var watchFolder = Prefs.defaultWatchFolder
    var openInEditor: (Clip) -> Void = { _ in }
    @State private var showMulticam = false
    @State private var showAudioReel = false
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHead("Drop Queue") {
                Button { showAudioReel = true } label: {
                    Image(systemName: "music.note.tv").font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.muted)
                .iconLabel("Create Audio-Only Promo Reel")
                Button { showMulticam = true } label: {
                    Image(systemName: "video.badge.plus").font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(queue.clips.count >= 2 ? Theme.accent : Theme.muted)
                .disabled(queue.clips.count < 2)
                .iconLabel("Multicam Beat-Cut Sync")
                Button { queue.pickFiles() } label: {
                    Image(systemName: "plus").font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.muted)
                .iconLabel("Add videos or audio file", key: "⌘O")
                Button { queue.revealDropFolder() } label: {
                    Image(systemName: "folder").font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.muted)
                .iconLabel("Reveal Drop Folder")
            }
            .padding(.horizontal, 16)
            .frame(height: 50)
            .sheet(isPresented: $showMulticam) {
                MulticamSyncSheet { built, angles in
                    editor.loadMulticam(built, angles: angles)
                    withAnimation(Theme.Motion.short) { router.mode = .editor }
                }
            }
            .sheet(isPresented: $showAudioReel) {
                AudioReelSheet(destinationFolder: queue.folder ?? URL(fileURLWithPath: watchFolder, isDirectory: true)) { createdURL in
                    queue.selectCreatedClip(createdURL)
                }
            }
            Divider().overlay(Theme.line)

            HStack(spacing: 6) {
                Image(systemName: "folder").font(.system(size: 11)).accessibilityHidden(true)
                Text(queue.folder?.lastPathComponent ?? "Drop Folder").lineLimit(1).truncationMode(.middle)
                Text("\(queue.clips.count) items").foregroundStyle(Theme.faint).monospacedDigit()
            }
            .font(Theme.Fonts.body(12.5))
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            if queue.clips.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(queue.clips) { clip in
                            Button { withAnimation(Theme.Motion.short) { queue.selection = clip.id } } label: {
                                MediaTile(clip: clip, selected: queue.selection == clip.id)
                            }
                            .buttonStyle(.plain)
                                .contextMenu {
                                    Button("Open in Editor") { openInEditor(clip) }
                                    Divider()
                                    Button("Copy") { queue.copyToPasteboard(clip.id) }
                                    Button("Duplicate") { queue.duplicate(clip.id) }
                                    Button("Copy Edits (FX, Style, Mix)") { queue.copyAttributes(clip.id) }
                                    Button("Paste Edits") { queue.pasteAttributes(to: clip.id) }
                                        .disabled(queue.copiedAttributes == nil)
                                    Divider()
                                    Button("Auto-Transcribe Captions") { queue.autoTranscribe(clip.id) }
                                    Button("Link Audio File…") { queue.pickMaster(for: clip.id) }
                                    Button("Re-Sync Audio") { queue.resync(clip.id) }
                                    if clip.isLinked {
                                        Button("Unlink Audio File") { queue.unlinkMaster(clip.id) }
                                    }
                                    if clip.analysis?.grid?.drop != nil {
                                        Button("Snap Trim In to 4 Bars Before Drop") { queue.snapTrimBeforeDrop(clip.id) }
                                    }
                                    Divider()
                                    Button("Reset All Edits") { queue.resetEdit(clip.id) }
                                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([clip.url]) }
                                    Divider()
                                    Button("Remove from Queue", role: .destructive) { queue.removeFromQueue(clip.id) }
                                }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .editorPanel()
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            // watch() creates the folder, so missing means it couldn't (unmounted drive, no permission).
            if let folder = queue.folder, !FileManager.default.fileExists(atPath: folder.path) {
                ErrorFix("Drop folder missing.", fix: "Choose folder…") {
                    if let p = NSOpenPanel.folder(at: Prefs.home) { watchFolder = p }
                }
            }
            EditorButton(title: "Add Video…", systemImage: "plus") { queue.pickFiles() }
            EditorButton(title: "Audio-Only Reel…", systemImage: "music.note.tv") { showAudioReel = true }
        }
        .padding(16)
    }
}

private struct MediaTile: View {
    var clip: Clip
    var selected: Bool
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(4.0 / 5.0, contentMode: .fit)
                .overlay {
                    GeometryReader { g in
                        if let thumb = clip.thumb {
                            CachedThumbImage(url: thumb, width: g.size.width, height: g.size.height, cornerRadius: 2)
                        } else {
                            RoundedRectangle(cornerRadius: 2).fill(Theme.track)
                                .overlay(ProgressView().controlSize(.small))
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Text(Timecode.short(clip.duration))
                        .font(Theme.Fonts.mono(11.5, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Rectangle().fill(.black))
                        .padding(6)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 2)
                        .strokeBorder(selected ? Theme.accent : (hovering ? Theme.silver : Theme.line),
                                      lineWidth: selected ? 2 : 1)
                )
                .animation(Theme.Motion.micro, value: hovering)

            Text(clip.url.lastPathComponent)
                .font(Theme.Fonts.body(12.5))
                .foregroundStyle(selected ? Theme.accent : Theme.silver)
                .lineLimit(1)
                .truncationMode(.middle)
            ClipStatus(status: clip.status)
        }
        .contentShape(Rectangle())
        .onHover { h in if !ScrollActivity.isScrolling || !h { hovering = h } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(clip.url.lastPathComponent), \(Timecode.short(clip.duration)), \(clip.status.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ClipStatus: View {
    var status: Clip.Status

    var body: some View {
        GlassChip(status.rawValue, tone: {
            switch status {
            case .processing: .amber
            case .synced: .violet
            case .ready: .mint
            case .exported: .neutral
            }
        }())
        .contentTransition(.opacity)
        .animation(Theme.Motion.short, value: status)
    }
}

/// Sheet to lock 2–4 Drop Queue camera angles to one clean audio track and generate beat-synced cuts into Editor.
private struct MulticamSyncSheet: View {
    @Environment(DropQueue.self) private var queue
    @Environment(\.dismiss) private var dismiss
    var onComplete: ((project: Project, timelineOrigin: Double), [MulticamAngle]) -> Void

    @State private var picked: [URL] = []
    @State private var master: URL?
    @State private var pacing: MulticamPacing = .twoBars
    @State private var doubleOnDrop = true
    @State private var running = false
    @State private var progress = 0.0
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PanelHead("Multicam Beat-Cut Sync") {
                GlassChip("\(picked.count)/4 angles", tone: picked.count >= 2 ? .mint : .neutral)
            }
            Divider().overlay(Theme.line)

            VStack(alignment: .leading, spacing: 8) {
                Text("1. Pick 2–4 camera angles from Drop Queue")
                    .font(Theme.Fonts.medium(13)).foregroundStyle(Theme.slate)
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(queue.clips) { clip in
                            let idx = picked.firstIndex(of: clip.url)
                            Button { toggle(clip.url) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: idx != nil ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(idx != nil ? Theme.accent : Theme.muted)
                                    Text(clip.url.lastPathComponent)
                                        .font(Theme.Fonts.body(13)).foregroundStyle(Theme.slate)
                                        .lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    if let idx {
                                        GlassChip("Cam \(idx + 1)", tone: .violet)
                                    }
                                    Text(Timecode.short(clip.duration))
                                        .font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.muted)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 2).fill(idx != nil ? Theme.accentTint : Theme.surface2))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 170)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("2. Shared audio file").font(Theme.Fonts.medium(13)).foregroundStyle(Theme.slate)
                HStack(spacing: 10) {
                    Text(master?.lastPathComponent ?? "No audio file chosen")
                        .font(Theme.Fonts.mono(12.5))
                        .foregroundStyle(master == nil ? Theme.muted : Theme.slate)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    EditorButton(title: master == nil ? "Choose audio…" : "Change…") { pickAudio() }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 2).fill(Theme.surface2))
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.line))
            }

            HStack {
                Text("3. Cut pacing").font(Theme.Fonts.medium(13)).foregroundStyle(Theme.slate)
                Spacer()
                EditorSegments(options: MulticamPacing.allCases.map { ($0, $0.rawValue) }, selection: $pacing)
            }
            Toggle("Double cut speed after the drop", isOn: $doubleOnDrop)
                .font(Theme.Fonts.body(12.5))
            Text("Tip: once in Editor, press keys 1–4 while playing to live-switch angles at the playhead.")
                .font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.muted)

            if running {
                GlassBar(fraction: progress, tone: .violet)
            }
            if let error {
                ErrorFix(error)
            }

            HStack {
                Spacer()
                EditorButton(title: "Cancel", disabled: running) { dismiss() }.keyboardShortcut(.cancelAction)
                EditorButton(title: running ? "Syncing…" : "Sync & Beat-Cut → Editor",
                             systemImage: "waveform.path.ecg", primary: true,
                             disabled: running || picked.count < 2 || master == nil) {
                    runSync()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(Theme.surface)
        .onAppear {
            if picked.isEmpty {
                picked = Array(queue.clips.prefix(min(4, queue.clips.count)).map(\.url))
            }
            if master == nil, let path = queue.selected?.analysis?.masterPath ?? queue.clips.compactMap({ $0.analysis?.masterPath }).first {
                master = URL(fileURLWithPath: path)
            }
        }
    }

    private func toggle(_ url: URL) {
        if let i = picked.firstIndex(of: url) {
            picked.remove(at: i)
        } else if picked.count < 4 {
            picked.append(url)
        }
    }

    private func pickAudio() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.directoryURL = URL(fileURLWithPath: UserDefaults.standard.string(forKey: Prefs.mastersFolder) ?? Prefs.defaultMastersFolder)
        if panel.runModal() == .OK { master = panel.url }
    }

    private func runSync() {
        guard let master, picked.count >= 2 else { return }
        running = true
        progress = 0
        error = nil
        let videos = picked
        let pacing = pacing
        let doubleOnDrop = doubleOnDrop
        Task {
            do {
                let res = try await MulticamSync.align(videos: videos, master: master) { p in
                    Task { @MainActor in progress = p }
                }
                let built = MulticamSync.buildBeatCutProject(
                    angles: res.angles, master: master, masterDuration: res.masterDuration,
                    grid: res.grid, pacing: pacing, doubleOnDrop: doubleOnDrop
                )
                running = false
                onComplete(built, res.angles)
                dismiss()
            } catch {
                running = false
                self.error = error.localizedDescription
            }
        }
    }
}

/// Sheet to generate a 9:16 promo reel MP4 from an audio track + optional cover art with beat-reactive visualizer.
private struct AudioReelSheet: View {
    @Environment(\.dismiss) private var dismiss
    var destinationFolder: URL
    var onCreated: (URL) -> Void

    @State private var audioURL: URL?
    @State private var coverURL: URL?
    @State private var title = ""
    @State private var artist = ""
    @State private var startTime = 0.0
    @State private var duration = 15.0
    @State private var detectedBPM: Double?
    @State private var scanning = false
    @State private var running = false
    @State private var progress = 0.0
    @State private var error: String?
    @State private var scanTask: Task<Void, Never>?
    @State private var renderTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PanelHead("Audio-Only Promo Reel") {
                if let bpm = detectedBPM {
                    GlassChip("\(Int(bpm.rounded())) BPM", tone: .mint)
                }
            }
            Divider().overlay(Theme.line)

            VStack(alignment: .leading, spacing: 8) {
                Text("1. Audio track").font(Theme.Fonts.medium(13)).foregroundStyle(Theme.slate)
                HStack(spacing: 10) {
                    Text(audioURL?.lastPathComponent ?? "No audio file chosen")
                        .font(Theme.Fonts.mono(12.5))
                        .foregroundStyle(audioURL == nil ? Theme.muted : Theme.slate)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    EditorButton(title: audioURL == nil ? "Choose audio…" : "Change…") { pickAudio() }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 2).fill(Theme.surface2))
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.line))
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("2. Cover art (optional)").font(Theme.Fonts.medium(13)).foregroundStyle(Theme.slate)
                HStack(spacing: 10) {
                    Text(coverURL?.lastPathComponent ?? "Default studio vinyl backdrop")
                        .font(Theme.Fonts.mono(12.5))
                        .foregroundStyle(coverURL == nil ? Theme.muted : Theme.slate)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if coverURL != nil {
                        EditorButton(title: "Clear") { coverURL = nil }
                    }
                    EditorButton(title: coverURL == nil ? "Choose art…" : "Change…") { pickCover() }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 2).fill(Theme.surface2))
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.line))
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Track title").font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.muted)
                    TextField("Track title", text: $title).editorInput().font(Theme.Fonts.body(12.5))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Artist").font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.muted)
                    TextField("Artist", text: $artist).editorInput().font(Theme.Fonts.body(12.5))
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("3. Reel excerpt").font(Theme.Fonts.medium(13)).foregroundStyle(Theme.slate)
                    Spacer()
                    EditorButton(title: scanning ? "Finding…" : "Find Best Cut", systemImage: "sparkles",
                                 disabled: audioURL == nil || scanning || running) {
                        findBestCut()
                    }
                }
                HStack(spacing: 10) {
                    Text("Start \(Timecode.short(startTime))")
                        .font(Theme.Fonts.mono(12)).foregroundStyle(Theme.slate)
                    Stepper("", value: $startTime, in: 0...3600, step: 1).labelsHidden()
                    Spacer()
                    EditorSegments(options: [(10.0, "10 s"), (15.0, "15 s"), (20.0, "20 s"), (30.0, "30 s")], selection: $duration)
                }
            }

            if let error {
                Text(error).font(Theme.Fonts.body(12)).foregroundStyle(Theme.red)
            }

            if running {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: progress).tint(Theme.accent)
                    Text("Rendering 9:16 visualizer reel… \(Int((progress * 100).rounded()))%")
                        .font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.muted)
                }
            }

            HStack {
                Spacer()
                EditorButton(title: running ? "Cancel Render" : "Cancel") {
                    scanTask?.cancel()
                    renderTask?.cancel()
                    dismiss()
                }
                EditorButton(title: running ? "Rendering…" : "Generate Reel", systemImage: "wand.and.stars",
                             active: true, disabled: audioURL == nil || running) {
                    generateReel()
                }
            }
        }
        .padding(20)
        .frame(width: 480)
        .background(Theme.surface)
        .onDisappear {
            scanTask?.cancel()
            renderTask?.cancel()
        }
    }

    private func pickAudio() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.directoryURL = URL(fileURLWithPath: UserDefaults.standard.string(forKey: Prefs.mastersFolder) ?? Prefs.defaultMastersFolder)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        scanTask?.cancel()
        scanning = false
        audioURL = url
        if title.isEmpty { title = url.deletingPathExtension().lastPathComponent }
        detectedBPM = nil
        error = nil
    }

    private func pickCover() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        coverURL = url
    }

    private func findBestCut() {
        guard let audioURL else { return }
        scanTask?.cancel()
        scanning = true
        error = nil
        let targetDur = duration
        let pickedAudio = audioURL
        scanTask = Task {
            do {
                let res = try await AudioReelGenerator.suggestBestWindow(audioURL: pickedAudio, desiredDuration: targetDur)
                guard !Task.isCancelled, self.audioURL == pickedAudio else { return }
                startTime = res.start.rounded()
                duration = [10.0, 15.0, 20.0, 30.0].min(by: { abs($0 - res.duration) < abs($1 - res.duration) }) ?? res.duration
                detectedBPM = res.bpm
                scanning = false
                scanTask = nil
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.audioURL == pickedAudio else { return }
                scanning = false
                scanTask = nil
                self.error = error.localizedDescription
            }
        }
    }

    private func generateReel() {
        guard let audioURL else { return }
        renderTask?.cancel()
        running = true
        progress = 0
        error = nil
        let rawBase = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "\(audioURL.deletingPathExtension().lastPathComponent) promo"
            : "\(title.trimmingCharacters(in: .whitespacesAndNewlines)) promo"
        // Strip leading dots so DropQueue.scan() (.skipsHiddenFiles) never ignores the generated reel.
        let safeBase = String(rawBase.drop(while: { $0 == "." })).trimmingCharacters(in: .whitespacesAndNewlines)
        let outURL = Exporter.freeURL(in: destinationFolder, base: safeBase.isEmpty ? "Promo reel" : safeBase, ext: "mp4")
        let opts = AudioReelOptions(
            audioURL: audioURL,
            coverURL: coverURL,
            title: title,
            artist: artist,
            startTime: startTime,
            duration: duration
        )
        renderTask = Task {
            do {
                let rendered = try await AudioReelGenerator.generate(opts, to: outURL) { p in
                    Task { @MainActor in progress = p }
                }
                guard !Task.isCancelled else { return }
                running = false
                renderTask = nil
                onCreated(rendered)
                dismiss()
            } catch is CancellationError {
                running = false
                renderTask = nil
            } catch {
                guard !Task.isCancelled else { return }
                running = false
                renderTask = nil
                self.error = error.localizedDescription
            }
        }
    }
}
