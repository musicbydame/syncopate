import AppKit
import SwiftUI

/// Main window: unified top bar with Sync | Editor mode toggle, then either the auto-sync reel workspace
/// or the multi-track free-edit workspace inside the same window.
struct RootView: View {
    enum Mode: String { case sync, editor, autoEditor }

    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    @Environment(ProjectEditor.self) private var editor
    @AppStorage(Prefs.watchFolder) private var watchFolder = Prefs.defaultWatchFolder
    @State private var mode: Mode = .sync
    @AppStorage(Prefs.cineWorkspace) private var workspace = ""
    @AppStorage(Prefs.agentCLI) private var agentCLI = false
    @AppStorage("mediaRailOpen") private var railOpen = true
    @AppStorage("inspectorOpen") private var inspectorOpen = true
    @State private var dropping = false

    var body: some View {
        VStack(spacing: 8) {
            TopBar(mode: $mode, railOpen: $railOpen, inspectorOpen: $inspectorOpen)
            if mode == .sync {
                EditingWorkspace(railOpen: railOpen, inspectorOpen: inspectorOpen) {
                    QueueRail(openInEditor: openInEditor)
                } stage: {
                    StageView()
                } tools: {
                    InspectorView()
                } tracks: {
                    TimelineView(clip: queue.selected, openInEditor: openInEditor)
                }
            } else if mode == .autoEditor {
                autoEditor
            } else {
                EditorWindowView(railOpen: railOpen, inspectorOpen: inspectorOpen)
            }
        }
        .padding([.horizontal, .bottom], 8)
        .background(Glass.WindowBackdrop())
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(4)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        // Inner drop targets (tracks, master, stem) win over this one.
        .dropDestination(for: URL.self) { urls, _ in
            guard mode != .autoEditor else { return false }
            if mode == .editor { editor.add(urls) } else { queue.add(urls) }
            return true
        } isTargeted: { t in withAnimation(Theme.Motion.micro) { dropping = t } }
        .onOpenURL { url in
            guard agentCLI, url.absoluteString == "syncopate://auto-editor/rough-cut" else { return }
            mode = .autoEditor
            buildCut()
        }
        .task { queue.watch(watchFolder) }
        .onChange(of: watchFolder) { _, path in queue.watch(path) }
        .onChange(of: queue.selected, initial: true) { _, clip in Task { await playback.update(clip) } }
        .onChange(of: mode) { _, m in
            if m != .sync { playback.player.pause() }
            if m != .editor { editor.player.pause() }
        }
    }

    private var autoEditor: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 18) {
                PanelHead("Rough cut") {
                    SettingsLink { Image(systemName: "gearshape") }.accessibilityLabel("Settings")
                }
                Divider()
                Label("Cine3 workspace", systemImage: "folder")
                    .font(Theme.Fonts.medium(14))
                Text(workspace.isEmpty ? "Choose a folder containing raws/." : workspace)
                    .font(Theme.Fonts.mono(12)).foregroundStyle(Theme.muted)
                    .textSelection(.enabled)
                MiniPillButton(title: "Choose folder…") { chooseWorkspace() }
                Divider()
                Text("Append up to three seconds from the middle of each video in raws/, in filename order.")
                    .font(Theme.Fonts.body(14)).foregroundStyle(Theme.muted)
                GlassOrbButton(title: "Build Rough Cut", systemImage: "scissors", primary: true,
                               disabled: workspace.isEmpty || editor.buildingCut) { buildCut() }
                if editor.buildingCut { ProgressView() }
                if let message = editor.cutStatus {
                    if !editor.cutFailed {
                        Text(message)
                        MiniPillButton(title: "Open Editor") { withAnimation(Theme.Motion.short) { mode = .editor } }
                    } else if FileManager.default.fileExists(atPath: workspace + "/raws") {
                        ErrorFix(message, fix: "Show in Finder") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: workspace + "/raws", isDirectory: true))
                        }
                    } else {
                        ErrorFix(message, fix: "Choose folder…") { chooseWorkspace() }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(24).frame(width: 390).editorPanel()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PanelHead("Agent connection")
                    Divider()
                    AgentCLIControls()
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(24)
            }.editorPanel()
        }
        .foregroundStyle(Theme.slate)
        .animation(Theme.Motion.short, value: editor.buildingCut)
    }

    private func buildCut() {
        guard !workspace.isEmpty else { return }
        let root = URL(fileURLWithPath: workspace, isDirectory: true)
        Task { await editor.buildRoughCut(in: root) }
    }

    private func chooseWorkspace() {
        if let p = NSOpenPanel.folder(at: workspace.isEmpty ? Prefs.home : workspace) { workspace = p }
    }

    private func openInEditor(_ clip: Clip) {
        editor.add([clip.url])
        withAnimation(Theme.Motion.short) { mode = .editor }
    }
}

private struct TopBar: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    @Environment(ProjectEditor.self) private var editor
    @Binding var mode: RootView.Mode
    @Binding var railOpen: Bool
    @Binding var inspectorOpen: Bool
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(spacing: 14) {
            Wordmark()
            Rectangle().fill(Theme.line2).frame(width: 1, height: 24)
            GlassSegmentBar(options: [(RootView.Mode.sync, "Sync"), (RootView.Mode.editor, "Editor"), (.autoEditor, "Auto Editor")], selection: $mode)
                .accessibilityLabel("Workspace")
                .help("Workspace (⇧⌘E)")
            Button("") { withAnimation(Theme.Motion.short) { mode = mode == .sync ? .editor : .sync } }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .opacity(0).frame(width: 0, height: 0).allowsHitTesting(false)

            if mode != .autoEditor {
                Rectangle().fill(Theme.line2).frame(width: 1, height: 20)
                Button {
                    withAnimation(Theme.Motion.move) { railOpen.toggle() }
                } label: {
                    Image(systemName: "sidebar.left").font(.system(size: 14, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(railOpen ? Theme.slate : Theme.muted)
                .keyboardShortcut("0", modifiers: .command)
                .iconLabel(mode == .sync ? "Drop Queue" : "Media", key: "⌘0")
                .accessibilityValue(railOpen ? "Shown" : "Hidden")
                Button {
                    withAnimation(Theme.Motion.move) { inspectorOpen.toggle() }
                } label: {
                    Image(systemName: "sidebar.right").font(.system(size: 14, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(inspectorOpen ? Theme.slate : Theme.muted)
                .keyboardShortcut("9", modifiers: .command)
                .iconLabel("Inspector", key: "⌘9")
                .accessibilityValue(inspectorOpen ? "Shown" : "Hidden")
            }
            if mode == .sync {
                HStack(spacing: 6) {
                    Text(queue.folder?.lastPathComponent ?? "Drop Folder")
                        .foregroundStyle(Theme.muted)
                    if let clip = queue.selected {
                        Text("/").foregroundStyle(Theme.faint)
                        Text(clip.name).foregroundStyle(Theme.slate)
                    }
                }
                .font(Theme.Fonts.medium(15))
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
                ExportButton(progress: playback.exportProgress, disabled: queue.selected?.duration == nil,
                             duration: queue.selected.map { $0.trimOut - $0.edit.trimIn } ?? 0) { settings in
                    guard let id = queue.selected?.id else { throw CocoaError(.fileReadUnknown) }
                    let url = try await playback.export(settings)
                    queue.setStatus(id, .exported)
                    return url
                }
            } else if mode == .editor {
                Rectangle().fill(Theme.line2).frame(width: 1, height: 20)
                GlassSegmentBar(options: [(false, "9:16"), (true, "16:9")], selection: Binding(
                    get: { editor.project.landscape }, set: { editor.setLandscape($0) }))
                    .accessibilityLabel("Canvas aspect")
                    .help("Canvas aspect")
                Spacer()
                HStack(spacing: 12) {
                    Button { editor.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                        .disabled(!editor.canUndo).iconLabel("Undo", key: "⌘Z")
                    Button { editor.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                        .disabled(!editor.canRedo).iconLabel("Redo", key: "⇧⌘Z")
                }
                .buttonStyle(.plain)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.slate)
                ExportButton(progress: editor.exportProgress, disabled: editor.project.clips.isEmpty,
                             duration: editor.project.duration, landscape: editor.project.landscape) { try await editor.export($0) }
            }
            if mode == .autoEditor { Spacer() }
            Button {
                // SwiftUI's Settings scene window; close it if open, else open it.
                if let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" }), w.isVisible {
                    w.close()
                } else {
                    openSettings()
                }
            } label: {
                Image(systemName: "gearshape").font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.slate)
            .iconLabel("Settings", key: "⌘,")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// Opaque control surfaces keep fine text stable over the window backdrop.
struct EditorPanel: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        content
            .background(PanelSurface())
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.line2, lineWidth: 1).allowsHitTesting(false))
            .overlay(shape.inset(by: 1).strokeBorder(Glass.rim, lineWidth: 0.5).allowsHitTesting(false))
    }
}

extension View {
    func editorPanel() -> some View { modifier(EditorPanel()) }
}
