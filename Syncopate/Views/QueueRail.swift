import SwiftUI

/// Left zone: the Drop Queue as a 2-column media grid with status pills.
struct QueueRail: View {
    @Environment(DropQueue.self) private var queue
    @AppStorage(Prefs.watchFolder) private var watchFolder = Prefs.defaultWatchFolder
    var openInEditor: (Clip) -> Void = { _ in }
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHead("Drop Queue") {
                Button { queue.pickFiles() } label: {
                    Image(systemName: "plus").font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.muted)
                .keyboardShortcut("o", modifiers: .command)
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
            Divider().overlay(Theme.line)

            HStack(spacing: 6) {
                Image(systemName: "folder").font(.system(size: 11)).accessibilityHidden(true)
                Text(queue.folder?.lastPathComponent ?? "—")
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
            GlassOrbButton(title: "Add Video…", systemImage: "plus") { queue.pickFiles() }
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
                            CachedThumbImage(url: thumb, width: g.size.width, height: g.size.height, cornerRadius: 6)
                        } else {
                            RoundedRectangle(cornerRadius: 6).fill(Theme.track)
                                .overlay(ProgressView().controlSize(.small))
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Text(Timecode.short(clip.duration))
                        .font(Theme.Fonts.mono(11.5, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Capsule().fill(.black.opacity(0.55)))
                        .padding(6)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(selected ? Theme.violet : (hovering ? Theme.line2 : Theme.line),
                                      lineWidth: selected ? 2 : 1)
                )
                .overlay {
                    if hovering {
                        DitherWavesOverlay(palette: .music, intensity: 0.25, cornerRadius: 6, speed: 0.4)
                            .opacity(0.35)
                            .transition(.opacity)
                    }
                }
                .scaleEffect(hovering && !selected ? 1.015 : 1)
                .animation(Theme.Motion.micro, value: hovering)

            Text(clip.url.lastPathComponent)
                .font(Theme.Fonts.body(12.5))
                .foregroundStyle(selected ? Theme.slate : Theme.silver)
                .lineLimit(1)
                .truncationMode(.middle)
            StatusPill(status: clip.status)
        }
        .contentShape(Rectangle())
        .onHover { h in if !ScrollActivity.isScrolling || !h { hovering = h } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(clip.url.lastPathComponent), \(Timecode.short(clip.duration)), \(clip.status.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct StatusPill: View {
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
