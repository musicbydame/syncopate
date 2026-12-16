import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Right zone: clip card, best reel cuts, presets, and context tabs (Audio, Captions, FX, Hooks).
struct InspectorView: View {
    enum Tab: String, CaseIterable { case audio = "Audio", captions = "Captions", fx = "FX", hooks = "Hooks" }

    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    @State private var tab: Tab = .audio
    @State private var stylePackStatus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHead("Clip", meta: queue.selected?.status.rawValue ?? "")
                .padding(.horizontal, 16)
                .frame(height: 50)
            Divider().overlay(Theme.line)
            if queue.selected == nil {
                ContentUnavailableView("Select a clip", systemImage: "film", description: Text("Choose a video in the Drop Queue to edit audio, captions and effects."))
            } else {
                clipCard.padding(16)
            }
            if let clip = queue.selected {
                VStack(alignment: .leading, spacing: 10) {
                    PresetChips { p in
                        var e = clip.edit; e.apply(p); return e == clip.edit
                    } apply: { p in queue.updateEdit(clip.id) { $0.apply(p) } }
                    HStack(spacing: 6) {
                        EditorButton(title: "Save Pack…", systemImage: "square.and.arrow.down") {
                            exportStylePack(for: clip)
                        }
                        EditorButton(title: "Load Pack…", systemImage: "square.and.arrow.up") {
                            importStylePack(for: clip)
                        }
                        if let status = stylePackStatus {
                            Text(status)
                                .font(Theme.Fonts.body(11))
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                        }
                    }
                    bestCuts(for: clip)
                }
                .padding([.horizontal, .bottom], 16)
            }
            EditorialTabBar(options: Tab.allCases.map { ($0, $0.rawValue) }, selection: $tab)
                .disabled(queue.selected == nil)
                .accessibilityLabel("Inspector")
                .padding(.horizontal, 16)
            Group {
                switch tab {
                case .audio: audio
                case .captions: captions
                case .fx: fx
                case .hooks: hooks
                }
            }
            .padding(16)
            .id(tab)
            .transition(.opacity.combined(with: .offset(y: 6)))
            .animation(Theme.Motion.enter, value: tab)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .editorPanel()
        .onChange(of: queue.selectedFX) { _, id in if id != nil { tab = .fx } }
        .onChange(of: queue.selectedCaption) { _, id in if id != nil { tab = .captions } }
    }

    private func exportStylePack(for clip: Clip) {
        let panel = NSSavePanel()
        panel.title = "Save Style Pack"
        panel.nameFieldStringValue = "\(clip.name).\(StylePack.fileExtension)"
        panel.allowedContentTypes = [UTType(filenameExtension: StylePack.fileExtension) ?? .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let pack = StylePack(name: url.deletingPathExtension().lastPathComponent, from: clip.edit)
        do {
            try pack.encodeJSON().write(to: url, options: .atomic)
            stylePackStatus = "Saved pack"
        } catch {
            stylePackStatus = "Save failed"
        }
    }

    private func importStylePack(for clip: Clip) {
        let panel = NSOpenPanel()
        panel.title = "Load Style Pack"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: StylePack.fileExtension) ?? .json, .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let pack = try StylePack.decodeJSON(data)
            queue.updateEdit(clip.id) { $0.apply(pack) }
            stylePackStatus = "Applied \(pack.name)"
        } catch {
            stylePackStatus = "Invalid pack"
        }
    }

    @ViewBuilder private func bestCuts(for clip: Clip) -> some View {
        let cuts = clip.duration.map { dur in
            BeatGridAnalyzer.suggestCuts(
                duration: dur, grid: clip.analysis?.grid, peaks: clip.analysis?.peaks ?? [],
                peaksRate: clip.analysis?.peaksRate, offset: clip.analysis?.offset ?? 0,
                nudge: clip.edit.nudge, captions: clip.edit.captions
            )
        } ?? []
        if !cuts.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Best Reel Cuts")
                    .font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.muted)
                FlowHStack(spacing: 6) {
                    ForEach(cuts) { cut in
                        let active = abs(clip.edit.trimIn - cut.start) < 0.2 && abs(clip.trimOut - cut.end) < 0.2
                        EditorButton(title: cut.title, systemImage: "scissors", active: active) {
                            queue.updateEdit(clip.id) {
                                $0.trimIn = cut.start
                                $0.trimOut = cut.end
                            }
                            playback.seek(cut.start)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var clipCard: some View {
        if let clip = queue.selected {
            HStack(spacing: 14) {
                if let thumb = clip.thumb {
                    CachedThumbImage(url: thumb, width: 54, height: 72, cornerRadius: 2)
                } else {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.track).frame(width: 54, height: 72)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(clip.url.lastPathComponent)
                        .font(Theme.Fonts.medium(14.5))
                        .foregroundStyle(Theme.slate)
                        .lineLimit(1).truncationMode(.middle)
                    Text(Timecode.smpte(clip.duration, fps: clip.fps))
                        .font(Theme.Fonts.mono(12))
                        .foregroundStyle(Theme.muted)
                    Text(clip.meta)
                        .font(Theme.Fonts.mono(12))
                        .foregroundStyle(Theme.muted)
                }
            }
        }
    }

    @ViewBuilder private var audio: some View {
        if let clip = queue.selected {
            ScrollView { AudioInspectorView(clip: clip) }.scrollIndicators(.never)
        }
    }

    @ViewBuilder private var captions: some View {
        if let clip = queue.selected {
            ScrollView { CaptionsInspectorView(clip: clip) }.scrollIndicators(.never)
        }
    }

    @ViewBuilder private var fx: some View {
        if let clip = queue.selected {
            ScrollView { FXInspectorView(clip: clip) }.scrollIndicators(.never)
        }
    }

    @ViewBuilder private var hooks: some View {
        if let clip = queue.selected {
            ScrollView { HookInspectorView(clip: clip) }.scrollIndicators(.never)
        }
    }
}

/// Opening 0–3 s on-screen hook editor + Trial Reel A/B hook variant builder.
private struct HookInspectorView: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    @AppStorage(Prefs.hookCoachEngine) private var coachEngineRaw = HookCoach.Engine.localCLI.rawValue
    @AppStorage(Prefs.hookCoachOllamaModel) private var coachOllamaModel = ""
    @AppStorage(Prefs.hookCoachAnthropicModel) private var coachAnthropicModel = ""
    @AppStorage(Prefs.hookCoachOpenAIModel) private var coachOpenAIModel = ""
    @AppStorage(Prefs.hookCoachVoice) private var coachVoice = Prefs.defaultVoiceRules
    var clip: Clip

    @State private var coachTask: Task<Void, Never>?
    @State private var generating = false
    @State private var coachResult: HookCoachResult?
    @State private var coachError: String?
    @State private var copiedCaption = false
    @State private var copyResetTask: Task<Void, Never>?

    private let labels = ["Hook A", "Hook B", "Hook C"]

    private func variantBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: { index < clip.edit.hookVariants.count ? clip.edit.hookVariants[index] : "" },
            set: { value in
                queue.updateEdit(clip.id) { e in
                    while e.hookVariants.count <= index { e.hookVariants.append("") }
                    e.hookVariants[index] = value
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Opening Hook (0–3 s)").font(Theme.Fonts.medium(13)).foregroundStyle(Theme.slate)
                    Spacer()
                    EditorButton(title: "Loop 0–3 s", systemImage: "repeat", active: playback.looping) {
                        if !playback.looping { playback.toggleLoop() } else { playback.seek(playback.trimIn) }
                    }
                }
                TextField("e.g. Wait for the switch at 0:08", text: Binding(
                    get: { clip.edit.hookTitle },
                    set: { v in queue.updateEdit(clip.id) { $0.hookTitle = v } }
                ))
                .editorInput()
                .font(Theme.Fonts.body(13))
            }

            Divider().overlay(Theme.line)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Trial Reel A/B Variants").font(Theme.Fonts.medium(13)).foregroundStyle(Theme.slate)
                    Spacer()
                    EditorButton(title: generating ? "Writing…" : "Coach Hooks", systemImage: "sparkles",
                                 disabled: generating) {
                        runCoach()
                    }
                }
                Text("Add 2–3 opening hooks to export A/B/C Trial Reel files in one click from Export (⌘E).")
                    .font(Theme.Fonts.body(12)).foregroundStyle(Theme.muted)
                if let coachError {
                    Text(coachError).font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.red)
                }
                if let res = coachResult, !res.caption.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Suggested Caption").font(Theme.Fonts.medium(12)).foregroundStyle(Theme.slate)
                            Spacer()
                            EditorButton(title: copiedCaption ? "Copied" : "Copy", systemImage: "doc.on.doc") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(res.caption, forType: .string)
                                copiedCaption = true
                                copyResetTask?.cancel()
                                copyResetTask = Task {
                                    try? await Task.sleep(for: .seconds(2))
                                    guard !Task.isCancelled else { return }
                                    copiedCaption = false
                                }
                            }
                        }
                        Text(res.caption)
                            .font(Theme.Fonts.body(12))
                            .foregroundStyle(Theme.silver)
                            .textSelection(.enabled)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 2).fill(Theme.surface2))
                            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.line))
                    }
                }
                ForEach(0..<3, id: \.self) { i in
                    HStack(spacing: 8) {
                        TextField(labels[i], text: variantBinding(i))
                            .editorInput()
                            .font(Theme.Fonts.body(12.5))
                        let text = i < clip.edit.hookVariants.count ? clip.edit.hookVariants[i] : ""
                        EditorButton(title: "Preview", active: !text.isEmpty && clip.edit.hookTitle == text, disabled: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                            queue.updateEdit(clip.id) { $0.hookTitle = text }
                            playback.seek(playback.trimIn)
                        }
                    }
                }
            }

            Divider().overlay(Theme.line)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Track ID Lower-Third").font(Theme.Fonts.medium(13)).foregroundStyle(Theme.slate)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { clip.edit.trackID.enabled },
                        set: { on in queue.updateEdit(clip.id) { $0.trackID.enabled = on } }
                    ))
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                }
                if clip.edit.trackID.enabled {
                    TextField("Track title", text: Binding(
                        get: { clip.edit.trackID.title },
                        set: { v in queue.updateEdit(clip.id) { $0.trackID.title = v } }
                    ))
                    .editorInput().font(Theme.Fonts.body(12.5))
                    TextField("Artist", text: Binding(
                        get: { clip.edit.trackID.artist },
                        set: { v in queue.updateEdit(clip.id) { $0.trackID.artist = v } }
                    ))
                    .editorInput().font(Theme.Fonts.body(12.5))
                    TextField("Label or tag (optional, e.g. UNRELEASED)", text: Binding(
                        get: { clip.edit.trackID.label },
                        set: { v in queue.updateEdit(clip.id) { $0.trackID.label = v } }
                    ))
                    .editorInput().font(Theme.Fonts.body(12.5))
                    HStack(spacing: 6) {
                        EditorButton(title: "Start here", systemImage: "clock") {
                            queue.updateEdit(clip.id) { $0.trackID.startTime = playback.time }
                        }
                        if let drop = clip.analysis?.grid?.drop {
                            EditorButton(title: "At Drop", systemImage: "bolt") {
                                let at = max(clip.edit.trimIn, drop - clip.edit.nudge)
                                queue.updateEdit(clip.id) { $0.trackID.startTime = at }
                                playback.seek(at)
                            }
                        }
                        if clip.edit.trackID.startTime != nil {
                            EditorButton(title: "Auto", systemImage: "arrow.uturn.backward") {
                                queue.updateEdit(clip.id) { $0.trackID.startTime = nil }
                            }
                        }
                    }
                }
            }

            Divider().overlay(Theme.line)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Brand Watermark").font(Theme.Fonts.medium(13)).foregroundStyle(Theme.slate)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { clip.edit.watermark.enabled },
                        set: { on in queue.updateEdit(clip.id) { $0.watermark.enabled = on } }
                    ))
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                }
                if clip.edit.watermark.enabled {
                    TextField("@handle", text: Binding(
                        get: { clip.edit.watermark.handle },
                        set: { v in queue.updateEdit(clip.id) { $0.watermark.handle = v } }
                    ))
                    .editorInput().font(Theme.Fonts.body(12.5))
                    Picker("Corner", selection: Binding(
                        get: { clip.edit.watermark.corner },
                        set: { c in queue.updateEdit(clip.id) { $0.watermark.corner = c } }
                    )) {
                        ForEach(BrandWatermark.Corner.allCases, id: \.self) { c in
                            Text(c.rawValue).tag(c)
                        }
                    }
                    .pickerStyle(.menu)
                    .font(Theme.Fonts.body(12))
                    HStack(spacing: 8) {
                        Text("Opacity").font(Theme.Fonts.body(12)).foregroundStyle(Theme.muted)
                        EditorSlider(value: Binding(
                            get: { clip.edit.watermark.opacity },
                            set: { v in queue.updateEdit(clip.id, persist: false) { $0.watermark.opacity = v } }
                        ), in: 0.2...1.0) { editing in
                            if !editing { queue.updateEdit(clip.id) { _ in } }
                        }
                        .tint(Theme.accent)
                        Text("\(Int((clip.edit.watermark.opacity * 100).rounded()))%")
                            .font(Theme.Fonts.mono(11)).foregroundStyle(Theme.muted)
                            .frame(width: 34, alignment: .trailing)
                    }
                }
            }
        }
        .onChange(of: clip.id) { _, _ in
            coachTask?.cancel()
            coachTask = nil
            generating = false
            coachResult = nil
            coachError = nil
            copiedCaption = false
        }
    }

    private func runCoach() {
        coachTask?.cancel()
        generating = true
        coachError = nil
        let trimmedDur = max(0, clip.trimOut - clip.edit.trimIn)
        // Only report a drop timestamp when the drop actually falls inside the trimmed reel.
        let dropRel: Double? = clip.analysis?.grid?.drop.flatMap { raw in
            let at = raw - clip.edit.nudge
            guard at >= clip.edit.trimIn, at <= clip.trimOut else { return nil }
            return at - clip.edit.trimIn
        }
        let transcript = clip.edit.captions.map(\.text).joined(separator: " ")
        let ctx = HookCoach.Context(
            clipName: clip.name,
            duration: trimmedDur > 0 ? trimmedDur : (clip.duration ?? 0),
            bpm: clip.analysis?.grid?.bpm,
            dropTime: dropRel,
            transcript: transcript,
            trackTitle: clip.edit.trackID.title,
            artist: clip.edit.trackID.artist,
            voiceRules: coachVoice
        )
        let engine = HookCoach.Engine(rawValue: coachEngineRaw) ?? .localCLI
        let model: String = switch engine {
        case .localCLI: coachOllamaModel
        case .anthropic: coachAnthropicModel
        case .openai: coachOpenAIModel
        }
        let clipID = clip.id
        coachTask = Task {
            do {
                let res = try await HookCoach.generate(context: ctx, engine: engine, preferredModel: model)
                guard !Task.isCancelled else { return }
                coachResult = res
                queue.updateEdit(clipID) { e in
                    e.hookVariants = res.hooks
                    if let first = res.hooks.first { e.hookTitle = first }
                }
                if queue.selection == clipID { playback.seek(playback.trimIn) }
                generating = false
                coachTask = nil
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                coachError = error.localizedDescription
                generating = false
                coachTask = nil
            }
        }
    }
}

/// One-click presets as wrapping buttons with the current preset highlighted. Reel and Editor inspectors.
struct PresetChips: View {
    var isOn: (Preset) -> Bool
    var apply: (Preset) -> Void

    var body: some View {
        FlowHStack(spacing: 6) {
            ForEach(Preset.all, id: \.self) { p in
                EditorButton(title: p.name, active: isOn(p)) { withAnimation(Theme.Motion.short) { apply(p) } }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Presets")
    }
}
