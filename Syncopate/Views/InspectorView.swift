import SwiftUI

/// Right zone: clip card, then the context tabs. Hook comes back as a tab when it does something.
struct InspectorView: View {
    enum Tab: String, CaseIterable { case audio = "Audio", captions = "Captions", fx = "FX" }

    @Environment(DropQueue.self) private var queue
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
                PresetChips { p in
                    var e = clip.edit; e.apply(p); return e == clip.edit
                } apply: { p in queue.updateEdit(clip.id) { $0.apply(p) } }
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
