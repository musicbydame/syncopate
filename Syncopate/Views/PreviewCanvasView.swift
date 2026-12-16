import AVFoundation
import SwiftUI

/// 9:16 canvas: center-crop fill (16:9 sources crop to the middle), safe-zone ghosts, status overlay.
/// shortcut: AVPlayerLayer, not the Metal compositor; Phase 3 swaps in the AVVideoCompositing renderer for FX.
struct PreviewCanvasView: View {
    @Environment(Playback.self) private var playback
    @AppStorage(Prefs.safeZones) private var zones = "ig"
    var showHUD = true

    var body: some View {
        ZStack {
            PlayerLayerView(player: playback.player)
            if let e = playback.clip?.edit {
                if !e.captions.isEmpty {
                    CaptionOverlay(lines: e.captions, style: e.captionStyle, position: e.captionPosition, size: e.captionSize, time: playback.time)
                }
                if !e.hookTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HookBannerOverlay(text: e.hookTitle, trimIn: e.trimIn, time: playback.time)
                }
                if e.trackID.hasContent {
                    TrackIDOverlay(card: e.trackID, trimIn: e.trimIn, time: playback.time)
                }
                if e.watermark.hasContent {
                    WatermarkOverlay(watermark: e.watermark)
                }
            }
            SafeZoneOverlay(mode: zones)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview")
        .accessibilityAddTraits(.updatesFrequently)
        .aspectRatio(9.0 / 16.0, contentMode: .fit)
        .contentShape(Rectangle())
        .onTapGesture {
            AppRouter.clearTextFocus()
            playback.toggle()
        }
        .overlay(alignment: .top) {
            if showHUD, let hud = playback.hud {
                Text(hud)
                    .font(Theme.Fonts.medium(12.5))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Rectangle().fill(.black))
                    .overlay(Rectangle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                    .padding(.top, 14)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
    }
}

struct PlayerLayerView: NSViewRepresentable {
    var player: AVPlayer

    final class LayerView: NSView {
        let playerLayer = AVPlayerLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            playerLayer.videoGravity = .resizeAspectFill
            layer = playerLayer  // layer before wantsLayer = layer-hosting, so AppKit doesn't replace it
            wantsLayer = true
        }
        required init?(coder: NSCoder) { nil }
    }

    func makeNSView(context: Context) -> LayerView {
        let v = LayerView()
        v.playerLayer.player = player
        return v
    }

    func updateNSView(_ v: LayerView, context: Context) {}
}

/// Ghost outlines of platform UI, in 1080×1920 reference units.
struct SafeZoneOverlay: View {
    var mode: String

    private struct Zone { var rect: CGRect; var label: String }
    private static let ig: [Zone] = [
        Zone(rect: CGRect(x: 0, y: 0, width: 1080, height: 220), label: "Status · header"),
        Zone(rect: CGRect(x: 0, y: 1500, width: 1080, height: 420), label: "Caption · username"),
        Zone(rect: CGRect(x: 950, y: 860, width: 130, height: 640), label: "Actions"),
    ]
    private static let tiktok: [Zone] = [
        Zone(rect: CGRect(x: 0, y: 0, width: 1080, height: 150), label: "Status · tabs"),
        Zone(rect: CGRect(x: 0, y: 1440, width: 1080, height: 480), label: "Caption · username"),
        Zone(rect: CGRect(x: 930, y: 760, width: 150, height: 680), label: "Actions"),
    ]

    var body: some View {
        GeometryReader { g in
            let s = g.size.width / 1080
            ZStack(alignment: .topLeading) {
                if mode == "ig" || mode == "both" { zones(Self.ig, scale: s, tint: Theme.coral300, labelled: mode == "ig") }
                if mode == "tiktok" || mode == "both" { zones(Self.tiktok, scale: s, tint: Theme.mint, labelled: mode == "tiktok") }
            }
        }
        .allowsHitTesting(false)
        .animation(Theme.Motion.enter, value: mode)
    }

    private func zones(_ list: [Zone], scale s: CGFloat, tint: Color, labelled: Bool) -> some View {
        ForEach(list.indices, id: \.self) { i in
            let r = list[i].rect
            Rectangle()
                .fill(tint.opacity(0.08))
                .overlay(Rectangle().strokeBorder(tint.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .overlay(alignment: .center) {
                    if labelled && r.width > 300 {
                        Text(list[i].label).font(Theme.Fonts.body(10.5)).foregroundStyle(.white.opacity(0.7))
                    }
                }
                .frame(width: r.width * s, height: r.height * s)
                .offset(x: r.minX * s, y: r.minY * s)
                .transition(.opacity)
        }
    }
}

/// Distraction-free pop-out at iPhone proportions.
struct PhoneCheckView: View {
    @Environment(Playback.self) private var playback

    var body: some View {
        PreviewCanvasView(showHUD: false)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .onTapGesture { playback.toggle() }
            .accessibilityAction(named: playback.isPlaying ? "Pause" : "Play") { playback.toggle() }
            .preferredColorScheme(.dark)
    }
}
