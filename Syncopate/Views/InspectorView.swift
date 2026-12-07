import SwiftUI

/// Right zone: clip card, then the context tabs. Hook comes back as a tab when it does something.
struct InspectorView: View {
    enum Tab: String, CaseIterable { case audio = "Audio", captions = "Captions", fx = "FX" }

    @Environment(DropQueue.self) private var queue
    @State private var tab: Tab = .audio

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHead("Clip")
                .padding(.horizontal, 16)
                .frame(height: 50)
            Divider().overlay(Theme.line)
            clipCard
                .padding(16)
            EditorialTabBar(options: Tab.allCases.map { ($0, $0.rawValue) }, selection: $tab)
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
    }

    @ViewBuilder private var clipCard: some View {
        if let clip = queue.selected {
            HStack(spacing: 14) {
                if let thumb = clip.thumb {
                    CachedThumbImage(url: thumb, width: 54, height: 72, cornerRadius: 4)
                } else {
                    RoundedRectangle(cornerRadius: 4).fill(Theme.track).frame(width: 54, height: 72)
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
        } else {
            note("Select a clip in the Drop Queue.")
        }
    }

    @ViewBuilder private var audio: some View {
        if let clip = queue.selected {
            ScrollView { AudioInspectorView(clip: clip) }.scrollIndicators(.never)
        } else {
            note("Select a clip in the Drop Queue.")
        }
    }

    @ViewBuilder private var captions: some View {
        if let clip = queue.selected {
            ScrollView { CaptionsInspectorView(clip: clip) }.scrollIndicators(.never)
        } else {
            note("Select a clip in the Drop Queue.")
        }
    }

    @ViewBuilder private var fx: some View {
        if let clip = queue.selected {
            ScrollView { FXInspectorView(clip: clip) }.scrollIndicators(.never)
        } else {
            note("Select a clip in the Drop Queue.")
        }
    }

    private func note(_ s: String) -> some View {
        Text(s).font(Theme.Fonts.body(13)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}
