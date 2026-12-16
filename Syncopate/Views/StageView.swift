import SwiftUI

/// Center zone: 9:16 preview canvas with a transport bar and the producer shortcuts.
struct StageView: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Prefs.safeZones) private var zones = "ig"

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if queue.selected != nil {
                    PreviewCanvasView()
                        .transition(.opacity)
                } else {
                    Text("9:16")
                        .font(Theme.Fonts.mono(13))
                        .foregroundStyle(Color.white.opacity(0.35))
                }
            }
            .animation(Theme.Motion.enter, value: queue.selection)
            transport
                .transportBar()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .editorPanel()
        .animation(Theme.Motion.short, value: playback.looping)
    }

    private var transport: some View {
        let clip = queue.selected
        return HStack(spacing: 12) {
            HStack(spacing: 14) {
                Button {
                    let order = ["off", "ig", "tiktok", "both"]
                    zones = order[((order.firstIndex(of: zones) ?? 0) + 1) % order.count]
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: zones == "off" ? "rectangle.dashed" : "rectangle.inset.filled")
                        Text(["ig": "IG Reels", "tiktok": "TikTok", "both": "Both"][zones] ?? "Safe zones")
                            .font(Theme.Fonts.body(12.5))
                    }
                    .foregroundStyle(zones == "off" ? Theme.muted : Theme.slate)
                }
                .accessibilityLabel("Safe zones")
                .accessibilityValue(["ig": "IG Reels", "tiktok": "TikTok", "both": "Both"][zones] ?? "Off")
                .help("Safe zones")
                Button { openWindow(id: "phone") } label: { Image(systemName: "iphone") }
                    .foregroundStyle(Theme.muted)
                    .iconLabel("Phone check")
            }
            .layoutPriority(1)
            Spacer()
            Button { playback.seek(playback.trimIn) } label: { Image(systemName: "backward.end.fill") }
                .iconLabel("Back to in-point")
            Button { AppRouter.clearTextFocus(); playback.toggle() } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 19))
                    .frame(width: 22)
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
            .help("Play / Pause (Space)")
            HStack(spacing: 10) {
                Text(Timecode.smpte(clip == nil ? nil : playback.time, fps: clip?.fps))
                    .foregroundStyle(Theme.slate)
                ViewThatFits(in: .horizontal) {
                    Text("/ " + Timecode.smpte(clip?.duration, fps: clip?.fps)).foregroundStyle(Theme.muted)
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            .font(Theme.Fonts.mono(13, weight: .medium))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Time")
            .accessibilityValue("\(Timecode.smpte(clip == nil ? nil : playback.time, fps: clip?.fps)) of \(Timecode.smpte(clip?.duration, fps: clip?.fps))")
            Spacer()
            HStack(spacing: 8) {
                if let clip {
                    if queue.reframing.contains(clip.id) {
                        ProgressView().controlSize(.small).frame(width: 26, height: 26)
                            .help("Tracking subject with Vision…")
                    } else {
                        toggle("viewfinder.rectangular", "Smart Reframe (Vision subject tracking)", clip.edit.smartReframe) {
                            queue.toggleSmartReframe(clip.id)
                        }
                    }
                }
                toggle("repeat", "Loop hook (H)", playback.looping, playback.toggleLoop)
                toggle("mic", "Camera audio (M)", playback.monitor == .camera, playback.toggleMonitor)
                toggle("wand.and.stars", "Bypass FX (F)", playback.fxBypass, playback.toggleFX)
            }

        }
        .padding(.horizontal, 16)
        .buttonStyle(.plain)
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(Theme.slate)
        .disabled(clip == nil)
    }

    private func toggle(_ icon: String, _ label: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .foregroundStyle(on ? Theme.accentInk : Theme.silver)
                .frame(width: 26, height: 26)
                .background(Rectangle().fill(on ? Theme.accent : .clear))
                .contentShape(Rectangle())
        }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(on ? "On" : "Off")
        .animation(Theme.Motion.micro, value: on)
    }
}
