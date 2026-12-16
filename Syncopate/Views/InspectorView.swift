import SwiftUI

/// Right zone: clip card, best reel cuts, presets, and context tabs (Audio, Captions, FX, Hooks).
struct InspectorView: View {
    enum Tab: String, CaseIterable { case audio = "Audio", captions = "Captions", fx = "FX", hooks = "Hooks" }

    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    @State private var tab: Tab = .audio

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
    var clip: Clip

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
                Text("Trial Reel A/B Variants").font(Theme.Fonts.medium(13)).foregroundStyle(Theme.slate)
                Text("Add 2–3 opening hooks to export A/B/C Trial Reel files in one click from Export (⌘E).")
                    .font(Theme.Fonts.body(12)).foregroundStyle(Theme.muted)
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
