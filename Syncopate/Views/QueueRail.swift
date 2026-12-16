import SwiftUI

/// Left zone: the Drop Queue as a 2-column media grid with status labels.
struct QueueRail: View {
    @Environment(DropQueue.self) private var queue
    @Environment(ProjectEditor.self) private var editor
    @Environment(AppRouter.self) private var router
    @AppStorage(Prefs.watchFolder) private var watchFolder = Prefs.defaultWatchFolder
    var openInEditor: (Clip) -> Void = { _ in }
    @State private var showMulticam = false
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHead("Drop Queue") {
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
