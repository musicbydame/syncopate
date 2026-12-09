import Sparkle
import SwiftUI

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
    @State private var agentSession = AgentSession()
    @State private var queue = DropQueue()
    @State private var playback = Playback()
    @State private var editor = ProjectEditor()
    @AppStorage(Prefs.colorScheme) private var scheme = "system"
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
                .environment(queue)
                .environment(playback)
                .environment(editor)
                .environment(agentSession)
                .preferredColorScheme(preferred)
                .frame(minWidth: 1200, minHeight: 780)
                .onAppear { ScrollActivity.install() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(after: .appInfo) { CheckForUpdatesView(updater: updaterController.updater) }
            // Replaces New Window: every window shares one editor, so ⌘N means a new project.
            CommandGroup(replacing: .newItem) {
                Button("New Project") { editor.newProject() }.keyboardShortcut("n")
                Button("Open Project…") { editor.openPanel() }.keyboardShortcut("o", modifiers: [.command, .shift])
                RecentProjectsMenu(editor: editor)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save As…") { editor.saveAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Rename…") { editor.saveAs(rename: true) }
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
