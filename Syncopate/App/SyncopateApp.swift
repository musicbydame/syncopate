import SwiftUI

@main
struct SyncopateApp: App {
    @State private var queue = DropQueue()
    @State private var playback = Playback()
    @State private var editor = ProjectEditor()
    @AppStorage(Prefs.colorScheme) private var scheme = "system"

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
                .preferredColorScheme(preferred)
                .frame(minWidth: 1200, minHeight: 780)
                .onAppear { ScrollActivity.install() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)

        Window("Editor", id: "editor") {
            EditorWindowView()
                .environment(queue)
                .environment(editor)
                .preferredColorScheme(preferred)
                .frame(minWidth: 1100, minHeight: 760)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)

        Window("Phone Check", id: "phone") {
            PhoneCheckView().environment(playback)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 390, height: 844)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .preferredColorScheme(preferred)
        }
    }
}
