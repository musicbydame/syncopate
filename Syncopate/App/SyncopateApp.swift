import SwiftUI

@main
struct SyncopateApp: App {
    @State private var agentSession = AgentSession()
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
                .environment(editor)
                .environment(agentSession)
                .preferredColorScheme(preferred)
                .frame(minWidth: 1200, minHeight: 780)
                .onAppear { ScrollActivity.install() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)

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
