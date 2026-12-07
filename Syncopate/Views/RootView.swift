import AppKit
import SwiftUI

/// Mockup layout (design/final/editor-mockup.png): top bar, then Drop Queue | 9:16 preview | inspector
/// as floating panels, with the full-width 3-track timeline underneath.
struct RootView: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    @AppStorage(Prefs.watchFolder) private var watchFolder = Prefs.defaultWatchFolder
    @State private var railOpen = true
    @State private var dropping = false

    var body: some View {
        VStack(spacing: 8) {
            TopBar(railOpen: $railOpen)
            HStack(spacing: 8) {
                if railOpen {
                    QueueRail()
                        .frame(width: 300)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                StageView()
                InspectorView()
                    .frame(width: 340)
            }
            TimelineView(clip: queue.selected)
                .frame(height: 260)
        }
        .padding([.horizontal, .bottom], 8)
        .background(Theme.obsidian.ignoresSafeArea())
        .background(Theme.sidebarGlow.ignoresSafeArea())
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(4)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        // Inner drop targets (master, stem) win over this one.
        .dropDestination(for: URL.self) { urls, _ in
            queue.add(urls)
            return true
        } isTargeted: { t in withAnimation(Theme.Motion.micro) { dropping = t } }
        .task { queue.watch(watchFolder) }
        .onChange(of: watchFolder) { _, path in queue.watch(path) }
        .onChange(of: queue.selected, initial: true) { _, clip in Task { await playback.update(clip) } }
    }
}

private struct TopBar: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    @Binding var railOpen: Bool
    @State private var exportError: String?

    private func export() {
        guard let id = queue.selected?.id else { return }
        Task {
            do {
                let url = try await playback.export()
                queue.setStatus(id, .exported)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                exportError = error.localizedDescription
            }
        }
    }

    var body: some View {
        HStack(spacing: 18) {
            Wordmark()
            Rectangle().fill(Theme.line2).frame(width: 1, height: 26)
            Button {
                withAnimation(Theme.Motion.move) { railOpen.toggle() }
            } label: {
                Image(systemName: "sidebar.left").font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(railOpen ? Theme.slate : Theme.muted)
            .keyboardShortcut("0", modifiers: .command)
            .help("Toggle Drop Queue (⌘0)")
            HStack(spacing: 6) {
                Text(queue.folder?.lastPathComponent ?? "Drop Folder")
                    .foregroundStyle(Theme.muted)
                if let clip = queue.selected {
                    Text("/").foregroundStyle(Theme.faint)
                    Text(clip.name).foregroundStyle(Theme.slate)
                }
            }
            .font(Theme.Fonts.medium(16))
            .lineLimit(1)
            Spacer()
            if let bpm = queue.selected?.analysis?.grid?.bpm {
                Text(String(format: "%.1f BPM", bpm))
                    .font(Theme.Fonts.mono(13, weight: .medium))
                    .foregroundStyle(Theme.slate)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.line, lineWidth: 1))
                    .contentTransition(.numericText())
                    .transition(.opacity)
            }
            GlassOrbButton(title: playback.exportProgress.map { "Exporting \(Int($0 * 100))%" } ?? "Export",
                           systemImage: "square.and.arrow.up", primary: true,
                           disabled: queue.selected?.duration == nil || playback.exportProgress != nil) { export() }
                .keyboardShortcut("e", modifiers: .command)
                .help("Export a 1080×1920 MP4 to Movies/Syncopate Exports (⌘E)")
                .alert("Export failed", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
                } message: { Text(exportError ?? "") }
        }
        .padding(.leading, 84)  // clears the hidden title bar's traffic lights
        .padding(.trailing, 8)
        .frame(height: 52)
    }
}

/// Pickup mark + condensed wordmark, as in syncopate-lockup.png.
private struct Wordmark: View {
    private static let mark = Bundle.main.url(forResource: "pickup", withExtension: "svg").flatMap(NSImage.init(contentsOf:))

    var body: some View {
        HStack(spacing: 10) {
            if let mark = Self.mark {
                Image(nsImage: mark).resizable().aspectRatio(707.0 / 400.0, contentMode: .fit).frame(height: 20)
            }
            Text("SYNCOPATE")
                .font(.system(size: 21, weight: .bold).width(.condensed))
                .tracking(1.2)
                .foregroundStyle(Theme.slate)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Syncopate")
    }
}

/// Floating editor panel: rounded surface with a hairline, matching the mockup panels.
struct EditorPanel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

extension View {
    func editorPanel() -> some View { modifier(EditorPanel()) }
}
