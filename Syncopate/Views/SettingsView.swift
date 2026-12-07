import AppKit
import SwiftUI

/// ⌘, — tabs, all persisted to UserDefaults via `@AppStorage`.
struct SettingsView: View {
    enum Tab: String, CaseIterable {
        case folders = "Folders & Ingest", audio = "Audio & Sync", captions = "Captions", hooks = "Hooks & AI", appearance = "Appearance"
    }

    @State private var tab: Tab = .folders

    // Folders & Ingest
    @AppStorage(Prefs.watchFolder) private var watchFolder = Prefs.defaultWatchFolder
    @AppStorage(Prefs.mastersFolder) private var mastersFolder = Prefs.defaultMastersFolder
    @AppStorage(Prefs.autoProcess) private var autoProcess = true
    @AppStorage(Prefs.proxyCache) private var proxyCache = Prefs.defaultProxyCache
    @AppStorage(Prefs.startFresh) private var startFresh = false
    // Audio & Sync
    @AppStorage(Prefs.syncConfidence) private var syncConfidence = Prefs.defaultSyncConfidence
    @AppStorage(Prefs.studioBlend) private var studioBlend = 0.0
    @AppStorage(Prefs.clubBlend) private var clubBlend = 0.15
    @AppStorage(Prefs.targetLUFS) private var targetLUFS = "-14"
    @AppStorage(Prefs.truePeak) private var truePeak = -1.0
    // Captions
    @AppStorage(Prefs.whisperModel) private var whisperModel = Transcriber.models[0].id
    @AppStorage(Prefs.captionPreset) private var captionPreset = CaptionStyle.rise.rawValue
    @AppStorage(Prefs.dictionary) private var dictionary = Prefs.defaultDictionary
    // Hooks & AI
    @AppStorage(Prefs.hookEngine) private var hookEngine = "claude"
    @AppStorage(Prefs.snapshotPath) private var snapshotPath = Prefs.defaultSnapshotPath
    @AppStorage(Prefs.voiceRules) private var voiceRules = ""
    // Appearance
    @AppStorage(Prefs.colorScheme) private var colorScheme = "system"
    @AppStorage(Prefs.safeZones) private var safeZones = "ig"
    @AppStorage(Prefs.hapticSnap) private var hapticSnap = true

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Hooks & AI stays hidden until hook suggestions ship.
            EditorialTabBar(options: Tab.allCases.filter { $0 != .hooks }.map { ($0, $0.rawValue) }, selection: $tab)
            VStack(alignment: .leading, spacing: 16) {
                switch tab {
                case .folders: folders
                case .audio: audio
                case .captions: captions
                case .hooks: hooks
                case .appearance: appearance
                }
            }
            .id(tab)
            .transition(.opacity)
            .animation(Theme.Motion.enter, value: tab)
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(width: 640, height: 460, alignment: .topLeading)
        .background(Glass.WindowBackdrop())
    }

    // MARK: Tabs

    @ViewBuilder private var folders: some View {
        folderRow("Watched Drop Folder", $watchFolder)
        folderRow("Masters / Bounces", $mastersFolder)
        folderRow("Proxy & thumbnail cache", $proxyCache)
        toggle("Auto-process new drops", $autoProcess)
        toggle("Start fresh on launch", $startFresh)
    }

    @ViewBuilder private var audio: some View {
        labeled("Sample rate") { Text("48 kHz").font(Theme.Fonts.mono(13)).foregroundStyle(Theme.slate) }
        slider("Sync confidence threshold", $syncConfidence, 0.05...0.9, format: { "\(Int($0 * 100))%" })
        slider("Studio camera-mic blend", $studioBlend, 0...0.5, format: { "\(Int($0 * 100))%" })
        slider("Live DJ room blend (250 Hz HPF)", $clubBlend, 0...0.5, format: { "\(Int($0 * 100))%" })
        labeled("Loudness") {
            GlassSegmentBar(options: [("-14", "-14 LUFS"), ("-12", "-12 LUFS"), ("raw", "Raw Master")], selection: $targetLUFS)
        }
        labeled("True-peak ceiling") {
            GlassSegmentBar(options: [(-1.0, "-1.0 dBTP"), (-1.5, "-1.5 dBTP")], selection: $truePeak)
        }
    }

    @ViewBuilder private var captions: some View {
        labeled("Whisper model (macOS 15 only)") {
            GlassSegmentBar(options: Transcriber.models.map { ($0.id, $0.title) }, selection: $whisperModel)
        }
        labeled("Default preset") {
            Picker("", selection: $captionPreset) {
                ForEach(CaptionStyle.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            .labelsHidden().frame(width: 220)
        }
        GlassField(label: "Producer dictionary (comma-separated)", text: $dictionary)
    }

    @ViewBuilder private var hooks: some View {
        labeled("Hook engine") {
            GlassSegmentBar(options: [("claude", "Claude CLI"), ("api", "API"), ("offline", "Offline")], selection: $hookEngine)
        }
        GlassField(label: "Dame Hub snapshot.json (optional)", text: $snapshotPath)
        GlassField(label: "Voice rules", placeholder: "e.g. no emojis, lowercase, under 8 words", text: $voiceRules)
    }

    @ViewBuilder private var appearance: some View {
        labeled("Theme") {
            GlassSegmentBar(options: [("system", "System"), ("dark", "Dark Sunset"), ("light", "Light Sunset")], selection: $colorScheme)
        }
        labeled("Default safe zones") {
            GlassSegmentBar(options: [("ig", "IG Reels"), ("tiktok", "TikTok"), ("both", "Both"), ("off", "Off")], selection: $safeZones)
        }
        toggle("Haptic tick on beat / drop snap", $hapticSnap)
    }

    // MARK: Rows

    private func labeled<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack {
            Text(label).font(Theme.Fonts.body(13.5)).foregroundStyle(Theme.slate)
            Spacer()
            content()
        }
    }

    private func toggle(_ label: String, _ isOn: Binding<Bool>) -> some View {
        labeled(label) { GlassSwitch(isOn: isOn) }
    }

    private func slider(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                        format: @escaping (Double) -> String) -> some View {
        labeled(label) {
            Slider(value: value, in: range).frame(width: 180).tint(Theme.accent)
            Text(format(value.wrappedValue)).font(Theme.Fonts.mono(12.5)).foregroundStyle(Theme.muted)
                .frame(width: 44, alignment: .trailing)
        }
    }

    private func folderRow(_ label: String, _ path: Binding<String>) -> some View {
        labeled(label) {
            Text((path.wrappedValue as NSString).abbreviatingWithTildeInPath)
                .font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 260, alignment: .trailing)
            MiniPillButton(title: "Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.canCreateDirectories = true
                panel.directoryURL = URL(fileURLWithPath: path.wrappedValue)
                if panel.runModal() == .OK, let url = panel.url { path.wrappedValue = url.path }
            }
        }
    }
}
