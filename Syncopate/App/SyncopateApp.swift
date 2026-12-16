import AppKit
import Sparkle
import SwiftUI

/// Shared active workspace mode + window-level Premiere-style keyboard shortcut monitor.
@MainActor @Observable
final class AppRouter {
    var mode: RootView.Mode = .sync
    @ObservationIgnored private var monitor: Any?

    static func isEditingText(in window: NSWindow? = NSApp.keyWindow) -> Bool {
        guard let fr = window?.firstResponder else { return false }
        return fr is NSTextView || fr is NSText
    }

    /// True only when the main Syncopate window is active without sheets/modals and focus is not in text editing.
    static var canRouteTimelineCommand: Bool {
        guard NSApp.modalWindow == nil,
              let window = NSApp.keyWindow,
              window.title == "Syncopate",
              window.attachedSheet == nil,
              !isEditingText(in: window) else { return false }
        return true
    }

    static func clearTextFocus(in window: NSWindow? = NSApp.keyWindow) {
        guard let window, isEditingText(in: window) else { return }
        window.makeFirstResponder(nil)
    }

    func installKeyboardMonitor(queue: DropQueue, playback: Playback, editor: ProjectEditor) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak queue, weak playback, weak editor] event in
            guard let self, let queue, let playback, let editor else { return event }
            return self.handleKeyDown(event, queue: queue, playback: playback, editor: editor)
        }
    }

    private func handleKeyDown(_ event: NSEvent, queue: DropQueue, playback: Playback, editor: ProjectEditor) -> NSEvent? {
        guard NSApp.modalWindow == nil, let window = event.window, window.attachedSheet == nil else { return event }
        let isPhone = window.title == "Phone Check"
        let isMain = window.title == "Syncopate"
        guard isMain || isPhone else { return event }

        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let keyCode = event.keyCode
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Escape exits any active text field cleanly so typing never traps Space/Delete.
        if Self.isEditingText(in: window) {
            if keyCode == 53 && mods.isEmpty {
                window.makeFirstResponder(nil)
                return nil
            }
            return event
        }

        // Phone Check pop-out window: transport + producer shortcuts.
        if isPhone {
            return handleSyncKey(keyCode: keyCode, chars: chars, mods: mods, isRepeat: event.isARepeat,
                                 queue: queue, playback: playback, allowTimelineDelete: false) ? nil : event
        }

        switch mode {
        case .sync:
            return handleSyncKey(keyCode: keyCode, chars: chars, mods: mods, isRepeat: event.isARepeat,
                                 queue: queue, playback: playback, allowTimelineDelete: true) ? nil : event
        case .editor:
            return handleEditorKey(keyCode: keyCode, chars: chars, mods: mods, isRepeat: event.isARepeat,
                                   editor: editor) ? nil : event
        case .autoEditor:
            return event
        }
    }

    private func handleSyncKey(keyCode: UInt16, chars: String, mods: NSEvent.ModifierFlags, isRepeat: Bool,
                               queue: DropQueue, playback: Playback, allowTimelineDelete: Bool) -> Bool {
        if mods == .command, chars == "o" {
            if !isRepeat { queue.pickFiles() }
            return true
        }
        guard queue.selected != nil else { return false }

        switch (keyCode, chars, mods) {
        case (49, _, []): // Space
            if !isRepeat { playback.toggle() }
            return true
        case (_, "j", []):
            if !isRepeat { playback.shuttle(-1) }
            return true
        case (_, "k", []):
            if !isRepeat { playback.shuttle(0) }
            return true
        case (_, "l", []):
            if !isRepeat { playback.shuttle(1) }
            return true
        case (_, "h", []):
            if !isRepeat { playback.toggleLoop() }
            return true
        case (_, "b", []):
            if !isRepeat { playback.jumpToDrop() }
            return true
        case (_, "m", []):
            if !isRepeat { playback.toggleMonitor() }
            return true
        case (_, "f", []):
            if !isRepeat { playback.toggleFX() }
            return true
        case (_, "i", []):
            if !isRepeat, let clip = queue.selected {
                let t = min(playback.time, clip.trimOut - 0.5)
                queue.updateEdit(clip.id) { $0.trimIn = max(0, t) }
            }
            return true
        case (_, "o", []):
            if !isRepeat, let clip = queue.selected, let duration = clip.duration {
                let t = max(playback.time, clip.edit.trimIn + 0.5)
                queue.updateEdit(clip.id) { $0.trimOut = min(duration, t) }
            }
            return true
        case (123, _, []): // Left arrow
            playback.stepFrame(-1)
            return true
        case (124, _, []): // Right arrow
            playback.stepFrame(1)
            return true
        case (123, _, .shift):
            playback.stepBeat(-1)
            return true
        case (124, _, .shift):
            playback.stepBeat(1)
            return true
        case (115, _, []): // Home
            playback.seek(playback.trimIn)
            return true
        case (119, _, []): // End
            playback.seek(playback.trimOut)
            return true
        case (51, _, []), (117, _, []): // Backspace / Forward Delete
            guard allowTimelineDelete else { return false }
            if !isRepeat { queue.deleteSelectedTimelineItem() }
            return true
        case (53, _, []): // Escape
            guard allowTimelineDelete else { return false }
            queue.clearTimelineSelection()
            return true
        default:
            return false
        }
    }

    private func handleEditorKey(keyCode: UInt16, chars: String, mods: NSEvent.ModifierFlags, isRepeat: Bool,
                                 editor: ProjectEditor) -> Bool {
        switch (keyCode, chars, mods) {
        case (49, _, []): // Space
            if !isRepeat { editor.toggle() }
            return true
        case (_, "j", []):
            if !isRepeat { editor.shuttle(-1) }
            return true
        case (_, "k", []):
            if !isRepeat { editor.shuttle(0) }
            return true
        case (_, "l", []):
            if !isRepeat { editor.shuttle(1) }
            return true
        case (51, _, []), (117, _, []): // Backspace / Forward Delete
            if !isRepeat { editor.deleteSelected() }
            return true
        case (51, _, .shift), (117, _, .shift): // Shift + Delete (Ripple Delete)
            if !isRepeat { editor.rippleDeleteSelected() }
            return true
        case (123, _, []): // Left arrow
            editor.stepFrame(-1)
            return true
        case (124, _, []): // Right arrow
            editor.stepFrame(1)
            return true
        case (123, _, .shift):
            editor.stepFrame(-5)
            return true
        case (124, _, .shift):
            editor.stepFrame(5)
            return true
        case (115, _, []): // Home
            editor.seek(0)
            return true
        case (119, _, []): // End
            editor.seek(editor.project.duration)
            return true
        case (_, "c", []): // Razor / Split at playhead
            if !isRepeat { editor.splitAtPlayhead() }
            return true
        case (_, "k", .command), (_, "b", .command): // ⌘K / ⌘B Split
            if !isRepeat { editor.splitAtPlayhead() }
            return true
        case (24, _, []), (24, _, .shift), (24, _, .command): // = / + / ⌘= Zoom In
            editor.zoomIn()
            return true
        case (27, _, []), (27, _, .command): // - / ⌘- Zoom Out
            editor.zoomOut()
            return true
        case (_, "z", .shift): // ⇧Z Zoom Fit
            if !isRepeat { editor.zoomFit() }
            return true
        case (_, "e", .shift): // ⇧E Enable / Disable
            if !isRepeat { editor.toggleEnabledSelected() }
            return true
        case (_, "m", .shift): // ⇧M Mute / Unmute
            if !isRepeat { editor.toggleMuteSelected() }
            return true
        case (53, _, []): // Escape
            editor.clearSelection()
            return true
        case (_, "i", .command):
            if !isRepeat { editor.importFiles() }
            return true
        case (_, "d", .command):
            if !isRepeat { editor.duplicateSelected() }
            return true
        case (_, "1", []), (_, "2", []), (_, "3", []), (_, "4", []):
            guard !editor.multicamAngles.isEmpty, let n = Int(chars) else { return false }
            if !isRepeat { editor.switchMulticamAngle(n - 1) }
            return true
        default:
            return false
        }
    }
}

/// Sparkle's documented SwiftUI pattern: the menu item tracks `canCheckForUpdates`.
@MainActor
final class CheckForUpdatesViewModel: ObservableObject {
    @Published var canCheckForUpdates = false

    init(updater: SPUUpdater) {
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
    }
}

struct CheckForUpdatesView: View {
    @ObservedObject private var model: CheckForUpdatesViewModel
    private let updater: SPUUpdater

    init(updater: SPUUpdater) {
        self.updater = updater
        model = CheckForUpdatesViewModel(updater: updater)
    }

    var body: some View {
        Button("Check for Updates…", action: updater.checkForUpdates)
            .disabled(!model.canCheckForUpdates)
    }
}

/// A view, not inline commands, so the menu follows `recents` as it changes.
private struct RecentProjectsMenu: View {
    var editor: ProjectEditor

    var body: some View {
        Menu("Open Recent") {
            ForEach(editor.recents, id: \.self) { url in
                Button(url.deletingPathExtension().lastPathComponent) { editor.open(url) }
            }
            Divider()
            Button("Clear Menu") { editor.clearRecents() }.disabled(editor.recents.isEmpty)
        }
    }
}

@main
struct SyncopateApp: App {
    // Declared first: stored properties initialize in order, so prefs are imported before DropQueue reads them.
    private let importedLegacy: Void = Prefs.importLegacyDefaults()
    @State private var router = AppRouter()
    @State private var agentSession = AgentSession()
    @State private var queue = DropQueue()
    @State private var playback = Playback()
    @State private var editor = ProjectEditor()
    @AppStorage(Prefs.colorScheme) private var scheme = "dark"
    private let updaterController = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    private var preferred: ColorScheme? {
        switch scheme {
        case "dark": .dark
        case "light": .light
        default: nil
        }
    }

    var body: some Scene {
        WindowGroup("Syncopate") {
            RootView()
                .environment(router)
                .environment(queue)
                .environment(playback)
                .environment(editor)
                .environment(agentSession)
                .preferredColorScheme(preferred)
                .frame(minWidth: 1040, minHeight: 680)
                .onAppear {
                    ScrollActivity.install()
                    router.installKeyboardMonitor(queue: queue, playback: playback, editor: editor)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(after: .appInfo) { CheckForUpdatesView(updater: updaterController.updater) }
            // Replaces New Window: every window shares one editor, so ⌘N means a new project.
            CommandGroup(replacing: .newItem) {
                Button("New Project") { router.mode = .editor; editor.newProject() }.keyboardShortcut("n")
                Button("Open Project…") { router.mode = .editor; editor.openPanel() }.keyboardShortcut("o", modifiers: [.command, .shift])
                RecentProjectsMenu(editor: editor)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { if router.mode == .editor { editor.saveNow() } }
                    .keyboardShortcut("s")
                    .disabled(router.mode != .editor)
                Button("Save As…") { if router.mode == .editor { editor.saveAs() } }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(router.mode != .editor)
                Button("Rename…") { if router.mode == .editor { editor.saveAs(rename: true) } }
                    .disabled(router.mode != .editor)
                Divider()
                Button("Export FCPXML…") { if router.mode == .editor { editor.exportFCPXML() } }
                    .disabled(router.mode != .editor || editor.project.clips.isEmpty)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") {
                    if AppRouter.canRouteTimelineCommand && router.mode == .editor {
                        editor.undo()
                    } else if AppRouter.canRouteTimelineCommand && router.mode == .sync {
                        queue.undo()
                    } else {
                        NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                    }
                }.keyboardShortcut("z")
                Button("Redo") {
                    if AppRouter.canRouteTimelineCommand && router.mode == .editor {
                        editor.redo()
                    } else if AppRouter.canRouteTimelineCommand && router.mode == .sync {
                        queue.redo()
                    } else {
                        NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
                    }
                }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .pasteboard) {
                Button("Cut") {
                    if AppRouter.canRouteTimelineCommand && router.mode == .editor {
                        editor.cutSelected()
                    } else {
                        NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
                    }
                }.keyboardShortcut("x")
                Button("Copy") {
                    if AppRouter.canRouteTimelineCommand && router.mode == .editor {
                        editor.copySelected()
                    } else {
                        NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
                    }
                }.keyboardShortcut("c")
                Button("Paste") {
                    if AppRouter.canRouteTimelineCommand && router.mode == .editor {
                        editor.paste()
                    } else {
                        NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
                    }
                }.keyboardShortcut("v")
                Button("Delete") {
                    if AppRouter.canRouteTimelineCommand && router.mode == .editor {
                        editor.deleteSelected()
                    } else if AppRouter.canRouteTimelineCommand && router.mode == .sync {
                        queue.deleteSelectedTimelineItem()
                    } else {
                        NSApp.sendAction(#selector(NSText.delete(_:)), to: nil, from: nil)
                    }
                }
                Divider()
                Button("Select All") {
                    if AppRouter.canRouteTimelineCommand && router.mode == .editor {
                        editor.selectAll()
                    } else {
                        NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: nil)
                    }
                }.keyboardShortcut("a")
            }
        }

        Window("Phone Check", id: "phone") {
            PhoneCheckView().environment(playback).preferredColorScheme(preferred)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 390, height: 844)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environment(agentSession)
                .preferredColorScheme(preferred)
        }
    }
}
