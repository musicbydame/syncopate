import SwiftUI

/// Right zone: clip card, then the four context tabs. Content fills in phase by phase.
struct InspectorView: View {
    enum Tab: String, CaseIterable { case audio = "Audio", hook = "Hook", captions = "Captions", fx = "FX" }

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
                case .hook: note("Hook cards from keyframes, BPM and drop timing.")
                case .captions: note("Word-level captions, transcribed on this Mac.")
                case .fx: note("FX are opt-in. Nothing is applied until you add a pill.")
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
            VStack(alignment: .leading, spacing: 10) {
                row("Status", clip.status.rawValue)
                row("Frame", clip.size.map { "\(Int($0.width))×\(Int($0.height))" } ?? "—")
                note("Master sync, offset and loudness arrive in Phase 2.")
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(Theme.Fonts.body(13)).foregroundStyle(Theme.muted)
            Spacer()
            Text(v).font(Theme.Fonts.mono(13)).foregroundStyle(Theme.slate)
                .lineLimit(1).truncationMode(.middle)
        }
    }

    private func note(_ s: String) -> some View {
        Text(s).font(Theme.Fonts.body(13)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}
