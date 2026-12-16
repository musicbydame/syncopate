import AppKit
import OSLog
import SwiftUI

/// ⌘, — tabs, all persisted to UserDefaults via `@AppStorage`.
struct SettingsView: View {
    enum Tab: String, CaseIterable {
        case folders = "Folders & Ingest", autoEditor = "Auto Editor", audio = "Audio & Sync", captions = "Captions", hookCoach = "Hook Coach", appearance = "Appearance"
    }

    @State private var tab: Tab = .folders

    // Folders & Ingest
    @AppStorage(Prefs.watchFolder) private var watchFolder = Prefs.defaultWatchFolder
    @AppStorage(Prefs.mastersFolder) private var mastersFolder = Prefs.defaultMastersFolder
    @AppStorage(Prefs.autoProcess) private var autoProcess = true
    @AppStorage(Prefs.proxyCache) private var proxyCache = Prefs.defaultProxyCache
    @AppStorage(Prefs.startFresh) private var startFresh = true
    @AppStorage(Prefs.cineWorkspace) private var workspace = ""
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
    // Hook Coach
    @AppStorage(Prefs.hookCoachEngine) private var coachEngine = HookCoach.Engine.localCLI.rawValue
    @AppStorage(Prefs.hookCoachOllamaModel) private var coachOllamaModel = ""
    @AppStorage(Prefs.hookCoachAnthropicModel) private var coachAnthropicModel = ""
    @AppStorage(Prefs.hookCoachOpenAIModel) private var coachOpenAIModel = ""
    @AppStorage(Prefs.hookCoachVoice) private var coachVoice = Prefs.defaultVoiceRules
    @State private var anthropicKey = ""
    @State private var openaiKey = ""
    @State private var hasAnthropicKey = false
    @State private var hasOpenAIKey = false
    @State private var detectedLocalCLIs: [(name: String, url: URL)] = []
    @State private var keySavedMessage: String?
    @State private var diagResetTask: Task<Void, Never>?
    // Appearance
    @AppStorage(Prefs.colorScheme) private var colorScheme = "dark"
    @AppStorage(Prefs.safeZones) private var safeZones = "ig"
    @AppStorage(Prefs.hapticSnap) private var hapticSnap = true
    @State private var copiedDiagnostics = false

    var body: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Settings").font(Theme.Fonts.medium(18)).padding(10)
                ForEach(Tab.allCases, id: \.self) { item in
                    Button {
                        withAnimation(Theme.Motion.short) { tab = item }
                    } label: {
                        Label(item.rawValue, systemImage: symbol(item))
                            .font(Theme.Fonts.medium(13))
                            .foregroundStyle(tab == item ? Theme.accent : Theme.muted)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 2).fill(tab == item ? Theme.accentTint : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
                Spacer()
            }
            .padding(10).frame(width: 186).editorPanel()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PanelHead(tab.rawValue)
                    Divider()
                    switch tab {
                    case .autoEditor:
                        folderRow("Cine3 workspace", $workspace)
                        AgentCLIControls()
                    case .folders: folders
                    case .audio: audio
                    case .captions: captions
                    case .hookCoach: hookCoach
                    case .appearance: appearance
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .editorPanel()
            .id(tab)
            .transition(.opacity)
        }
        .padding(4)
        .frame(width: 844, height: 486)
        .background(Theme.obsidian.ignoresSafeArea())
    }

    private func symbol(_ item: Tab) -> String {
        switch item {
        case .folders: "folder"
        case .autoEditor: "scissors"
        case .audio: "waveform"
        case .captions: "captions.bubble"
        case .hookCoach: "sparkles"
        case .appearance: "circle.lefthalf.filled"
        }
    }

    // MARK: Tabs

    @ViewBuilder private var folders: some View {
        folderRow("Watched Drop Folder", $watchFolder)
        labeled("Cine3 renders") {
            EditorButton(title: "Connect Workspace…") { connectWorkspace() }
        }
        folderRow("Audio files folder", $mastersFolder)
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
            EditorSegments(options: [("-14", "-14 LUFS"), ("-12", "-12 LUFS"), ("raw", "Raw")], selection: $targetLUFS)
        }
        labeled("True-peak ceiling") {
            EditorSegments(options: [(-1.0, "-1.0 dBTP"), (-1.5, "-1.5 dBTP")], selection: $truePeak)
        }
    }

    private func connectWorkspace() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose a Cine3 workspace to use its output folder as your Watched Drop Folder."
        guard panel.runModal() == .OK, let root = panel.url else { return }
        let output = root.appendingPathComponent("output", isDirectory: true)
        guard (try? output.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            let alert = NSAlert()
            alert.messageText = "No output folder in that workspace."
            alert.addButton(withTitle: "Choose Again…")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn { connectWorkspace() }
            return
        }
        watchFolder = output.path
    }

    @ViewBuilder private var captions: some View {
        labeled("Whisper model") {
            EditorSegments(options: Transcriber.models.map { ($0.id, $0.title) }, selection: $whisperModel)
        }
        if #available(macOS 26, *) {
            Text("Apple Speech runs first. If it fails or finds no words, Syncopate retries with the selected Whisper model when installed.")
                .font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
        }
        labeled("Default preset") {
            EditorPicker(label: "Default preset", title: CaptionStyle(rawValue: captionPreset)?.title ?? captionPreset, selection: $captionPreset) {
                ForEach(CaptionStyle.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
        }
        GlassField(label: "Producer dictionary (comma-separated)", text: $dictionary)
    }

    @ViewBuilder private var hookCoach: some View {
        let engine = HookCoach.Engine(rawValue: coachEngine) ?? .localCLI
        labeled("Engine") {
            EditorSegments(options: HookCoach.Engine.allCases.map { ($0.rawValue, $0.title) }, selection: $coachEngine)
        }
        .onAppear { refreshCoachStatus() }
        .onChange(of: coachEngine) { _, _ in
            keySavedMessage = nil
            refreshCoachStatus()
        }
        if engine == .localCLI {
            Text(detectedLocalCLIs.isEmpty
                 ? "No local CLI detected. Install claude, codex, gemini, or ollama — or switch to Anthropic/OpenAI API."
                 : "Detected local CLI: \(detectedLocalCLIs.map(\.name).joined(separator: ", ")) (uses \(detectedLocalCLIs[0].name) first).")
                .font(Theme.Fonts.body(12.5))
                .foregroundStyle(detectedLocalCLIs.isEmpty ? Theme.amber : Theme.mint)
            GlassField(label: "Optional Ollama model (blank = llama3.2)", text: $coachOllamaModel)
        } else {
            let isAnthropic = engine == .anthropic
            let account = isAnthropic ? "anthropic" : "openai"
            let hasSaved = isAnthropic ? hasAnthropicKey : hasOpenAIKey
            let rawInput = isAnthropic ? anthropicKey : openaiKey
            let canSave = !rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            VStack(alignment: .leading, spacing: 8) {
                Text("\(engine.title) Key (stored locally in macOS Keychain)")
                    .font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.slate)
                HStack(spacing: 8) {
                    SecureField(hasSaved ? "Saved in Keychain (paste to replace)" : "Paste API key…",
                                text: isAnthropic ? $anthropicKey : $openaiKey)
                        .editorInput()
                        .font(Theme.Fonts.mono(12))
                    EditorButton(title: "Save Key", disabled: !canSave) {
                        let ok = HookCoach.Keychain.save(key: rawInput, account: account)
                        if ok {
                            if isAnthropic { anthropicKey = ""; hasAnthropicKey = true }
                            else { openaiKey = ""; hasOpenAIKey = true }
                            keySavedMessage = "Saved in Keychain"
                        } else {
                            keySavedMessage = "Could not save to Keychain"
                        }
                    }
                    if hasSaved {
                        EditorButton(title: "Remove") {
                            HookCoach.Keychain.delete(account: account)
                            if isAnthropic { hasAnthropicKey = false } else { hasOpenAIKey = false }
                            keySavedMessage = "Removed from Keychain"
                        }
                    }
                }
                if let msg = keySavedMessage {
                    Text(msg)
                        .font(Theme.Fonts.body(11.5))
                        .foregroundStyle(msg.contains("Could not") ? Theme.red : Theme.mint)
                }
            }
            GlassField(label: "Optional model override (blank = default)",
                       text: isAnthropic ? $coachAnthropicModel : $coachOpenAIModel)
        }
        GlassField(label: "Voice & hook rules", text: $coachVoice)
        Text("Local-first: runs directly via your local CLI or your own API key. Syncopate has no backend or subscription.")
            .font(Theme.Fonts.body(12)).foregroundStyle(Theme.muted)
    }

    private func refreshCoachStatus() {
        detectedLocalCLIs = HookCoach.detectLocalCLIs()
        hasAnthropicKey = HookCoach.Keychain.load(account: "anthropic") != nil
        hasOpenAIKey = HookCoach.Keychain.load(account: "openai") != nil
    }

    @ViewBuilder private var appearance: some View {
        labeled("Theme") {
            EditorSegments(options: [("system", "System"), ("light", "Light"), ("dark", "Dark")], selection: Binding(get: { colorScheme }, set: { new in
                guard new != colorScheme else { return }
                ThemeReveal.run() // snapshot old colours before SwiftUI redraws
                colorScheme = new
            }))
        }
        labeled("Default safe zones") {
            EditorSegments(options: [("ig", "IG Reels"), ("tiktok", "TikTok"), ("both", "Both"), ("off", "Off")], selection: $safeZones)
        }
        toggle("Haptic tick on beat / drop snap", $hapticSnap)
        labeled("Diagnostics") {
            EditorButton(title: copiedDiagnostics ? "Copied" : "Copy diagnostics") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(Self.diagnostics(), forType: .string)
                copiedDiagnostics = true
                diagResetTask?.cancel()
                diagResetTask = Task {
                    try? await Task.sleep(for: .seconds(2.5))
                    guard !Task.isCancelled else { return }
                    copiedDiagnostics = false
                }
            }
        }
    }

    /// Plain-text bug-report bundle: versions, hardware, non-path prefs and this run's app log.
    private static func diagnostics() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var chip = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &chip, &size, nil, 0)
        let d = UserDefaults.standard
        let prefs = [Prefs.autoProcess, Prefs.startFresh, Prefs.autoSync, Prefs.syncConfidence, Prefs.studioBlend,
                     Prefs.clubBlend, Prefs.targetLUFS, Prefs.truePeak, Prefs.whisperModel, Prefs.captionPreset,
                     Prefs.colorScheme, Prefs.safeZones, Prefs.hapticSnap, Prefs.agentCLI]
            .map { key in "\(key): \(d.object(forKey: key).map { "\($0)" } ?? "default")" }
        // shortcut: .currentProcessIdentifier only sees this launch's log, upgrade to a file log if earlier runs matter.
        let entries = (try? OSLogStore(scope: .currentProcessIdentifier)
            .getEntries(matching: NSPredicate(format: "subsystem == %@", "com.syncopate.app"))) ?? AnySequence([])
        let logLines = entries.compactMap { $0 as? OSLogEntryLog }.suffix(200)
            .map { "\($0.date.formatted(.iso8601)) \($0.composedMessage)" }
        return ([
            "Syncopate \(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Chip: \(String(decoding: chip.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))",
            "whisper-cli: \(Transcriber.cli == nil ? "missing" : "present")",
        ] + prefs + ["", "Log (last \(logLines.count)):"] + logLines).joined(separator: "\n")
    }

    // MARK: Rows

    private func labeled<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack {
            Text(label).font(Theme.Fonts.body(13.5)).foregroundStyle(Theme.slate).accessibilityHidden(true)
            Spacer()
            content()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private func toggle(_ label: String, _ isOn: Binding<Bool>) -> some View {
        labeled(label) { Toggle(label, isOn: isOn).toggleStyle(.checkbox).labelsHidden().accessibilityLabel(label) }
    }

    private func slider(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                        format: @escaping (Double) -> String) -> some View {
        labeled(label) {
            EditorSlider(value: value, in: range).frame(width: 180).tint(Theme.accent)
                .accessibilityLabel(label).accessibilityValue(format(value.wrappedValue))
            Text(format(value.wrappedValue)).font(Theme.Fonts.mono(12.5)).foregroundStyle(Theme.muted)
                .frame(width: 44, alignment: .trailing).accessibilityHidden(true)
        }
    }

    private func folderRow(_ label: String, _ path: Binding<String>) -> some View {
        let missing = !path.wrappedValue.isEmpty && !FileManager.default.fileExists(atPath: path.wrappedValue)
        return labeled(label) {
            Text((missing ? "Missing · " : "") + (path.wrappedValue as NSString).abbreviatingWithTildeInPath)
                .font(Theme.Fonts.body(12.5)).foregroundStyle(missing ? Theme.red : Theme.muted)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 260, alignment: .trailing)
            EditorButton(title: "Choose…") {
                if let p = NSOpenPanel.folder(at: path.wrappedValue) { path.wrappedValue = p }
            }
        }
    }
}

struct AgentCLIControls: View {
    @AppStorage(Prefs.agentCLI) private var enabled = false
    @AppStorage(Prefs.cineWorkspace) private var workspace = ""
    @AppStorage("agentClaudeProfile") private var profile = ""
    @AppStorage("agentExtraExecutables") private var extras = Data()
    @State private var detected: [URL] = []
    @Environment(AgentSession.self) private var session
    @State private var prompt = ""
    @State private var profiles: [String] = []
    @State private var error: ErrorFix?

    private var extraPaths: [String] {
        (try? JSONDecoder().decode([String].self, from: extras)) ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Allow agent CLI connection", isOn: $enabled)
            if enabled {
                TextField("Instructions for the agent", text: $prompt)
                    .editorInput()
                ForEach(detected, id: \.self) { url in
                    HStack {
                        Button("Send to " + (url.lastPathComponent == "agy" ? "Antigravity" : url.lastPathComponent)) {
                            send(url)
                        }
                        if url.lastPathComponent == "claude" {
                            ForEach(profiles, id: \.self) { path in
                                Button(URL(fileURLWithPath: path).lastPathComponent) { send(url, config: path) }
                            }
                        }
                    }
                    .disabled(session.running || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if detected.isEmpty { Text("No agent CLI detected.") }
                if session.running { Button("Stop agent") { session.stop() } }
                if !session.output.isEmpty {
                    ScrollView { Text(session.output).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(height: 120)
                }
                HStack {
                    Button("Add Claude profile…") {
                        if let url = pick(directory: true) { profile = url.path; refresh() }
                    }
                    Button("Refresh") { refresh() }
                    Button("Add CLI…") {
                        guard let url = pick(directory: false) else { return }
                        guard FileManager.default.isExecutableFile(atPath: url.path) else {
                            error = ErrorFix("Not an executable file.")
                            return
                        }
                        if !extraPaths.contains(url.path) {
                            extras = (try? JSONEncoder().encode(extraPaths + [url.path])) ?? extras
                        }
                        refresh()
                    }
                }
                Text("open -b com.syncopate.app '\(session.roughCutURL)'")
                    .font(Theme.Fonts.mono(12)).textSelection(.enabled)
                if let error { error }
            }
        }
        .buttonStyle(EditorButtonStyle())
        .onAppear { refresh() }
        .onChange(of: enabled) { _, value in
            if !value { session.stop() }
            refresh()
        }
    }

    private func refresh() {
        let paths = (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":")
        // Prefer fixed Homebrew/system dirs before writable user/PATH dirs to prevent binary hijacking.
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", Prefs.home + "/.local/bin"] + paths
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let siblings = (try? fm.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)) ?? []
        let nested = (try? fm.contentsOfDirectory(at: home.appendingPathComponent(".claude/profiles"),
                                                  includingPropertiesForKeys: nil)) ?? []
        let candidates = siblings.filter { $0.lastPathComponent.hasPrefix(".claude-") || $0.lastPathComponent.hasPrefix(".claude_") } + nested
        var profilePaths = candidates.filter { folder in
            ["settings.json", ".claude.json", ".credentials.json"].contains { fm.fileExists(atPath: folder.appendingPathComponent($0).path) }
        }.map(\.path)
        if !profile.isEmpty { profilePaths.append(profile) }
        profiles = Array(Set(profilePaths)).sorted()
        let found = ["claude", "codex", "agy", "gemini", "opencode", "aider", "copilot"].compactMap { name in
            dirs.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
                .first { fm.isExecutableFile(atPath: $0.path) }
        }
        detected = Array(Set(found + extraPaths.filter(fm.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }))
            .sorted { $0.path < $1.path }
    }

    private func pick(directory: Bool) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directory
        panel.canChooseFiles = !directory
        panel.showsHiddenFiles = true
        panel.message = directory ? "Choose the Claude configuration directory for your second account." : "Choose a CLI executable."
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func send(_ url: URL, config: String? = nil) {
        var directory: ObjCBool = false
        let trimmed = workspace.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            error = ErrorFix("Choose a dedicated Cine3 workspace folder.", fix: "Choose folder…") {
                if let p = NSOpenPanel.folder(at: Prefs.home) { workspace = p; error = nil }
            }
            return
        }
        let resolved = URL(fileURLWithPath: trimmed).resolvingSymlinksInPath().standardizedFileURL.path
        let homeResolved = URL(fileURLWithPath: Prefs.home).resolvingSymlinksInPath().standardizedFileURL.path
        guard resolved != "/", resolved != homeResolved,
              FileManager.default.fileExists(atPath: resolved, isDirectory: &directory), directory.boolValue else {
            error = ErrorFix("Choose a dedicated Cine3 workspace folder (not / or Home).", fix: "Choose folder…") {
                if let p = NSOpenPanel.folder(at: trimmed) { workspace = p; error = nil }
            }
            return
        }
        error = nil
        session.start(url, prompt: prompt, workspace: resolved, config: config)
    }
}

@MainActor @Observable
final class AgentSession {
    let urlToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    var roughCutURL: String { "syncopate://auto-editor/rough-cut?token=\(urlToken)" }

    private var process: Process?
    private var stoppedByUser = false
    @ObservationIgnored private var terminateObserver: Any?
    var running: Bool { process != nil }
    private(set) var output = ""

    init() {
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    func stop() {
        stoppedByUser = true
        if let process, process.isRunning { process.terminate() }
    }

    func start(_ url: URL, prompt: String, workspace: String, config: String?) {
        guard !running else { return }
        let task = Process()
        task.executableURL = url
        task.currentDirectoryURL = URL(fileURLWithPath: workspace)
        // Keep leading dashes in user text from becoming CLI options.
        let input = "Editing request: " + prompt
        switch url.lastPathComponent {
        case "codex": task.arguments = ["exec", "--skip-git-repo-check", "--", input]
        case "claude", "agy", "gemini", "copilot": task.arguments = ["-p", input]
        case "opencode": task.arguments = ["run", input]
        case "aider": task.arguments = ["--message", input]
        default: task.arguments = [input]
        }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = [url.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", Prefs.home + "/.local/bin", env["PATH"] ?? "/usr/bin:/bin"].joined(separator: ":")
        if let config { env["CLAUDE_CONFIG_DIR"] = config }
        env["SYNCOPATE_ROUGH_CUT_URL"] = roughCutURL
        task.environment = env
        let pipe = Pipe()
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = pipe
        task.standardError = pipe
        do {
            try task.run()
            process = task
            stoppedByUser = false
            output = "Running " + url.lastPathComponent + "…"
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var tail = Data()
                var readError: Error?
                let reader = pipe.fileHandleForReading
                do {
                    while let chunk = try reader.read(upToCount: 16384), !chunk.isEmpty {
                        tail.append(chunk)
                        if tail.count > 65536 { tail.removeFirst(tail.count - 65536) }
                    }
                } catch {
                    readError = error
                }
                task.waitUntilExit()
                let status = task.terminationStatus
                let text = String(decoding: tail, as: UTF8.self)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.stoppedByUser {
                        self.output = text.isEmpty ? "Stopped." : text + "\nStopped."
                    } else if let readError, status != 0 {
                        self.output = readError.localizedDescription
                    } else {
                        self.output = (status == 0 ? "" : "Exit \(status)\n") + (text.isEmpty ? "Finished." : text)
                    }
                    self.process = nil
                }
            }
        } catch { output = error.localizedDescription }
    }
}
