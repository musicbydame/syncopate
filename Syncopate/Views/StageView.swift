import SwiftUI

/// Center zone: 9:16 preview canvas with a transport bar and the producer shortcuts.
struct StageView: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Prefs.safeZones) private var zones = "ig"

    var body: some View {
        ZStack(alignment: .bottom) {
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
                .frame(maxWidth: 720)
                .liquidGlass(in: Capsule(), tint: .black.opacity(0.3))
                .environment(\.colorScheme, .dark)  // glass over footage reads light-on-dark in both themes
                .padding(.horizontal, 16).padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .editorPanel()
        .background { shortcuts }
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
            Button { playback.seek(0) } label: { Image(systemName: "backward.end.fill") }
                .iconLabel("Back to in-point")
            Button { playback.toggle() } label: {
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
                toggle("repeat", "Loop hook (L)", playback.looping, playback.toggleLoop)
                toggle("mic", "Camera audio (M)", playback.monitor == .camera, playback.toggleMonitor)
                toggle("wand.and.stars", "Bypass FX (F)", playback.fxBypass, playback.toggleFX)
            }

        }
        .padding(.horizontal, 16)
        .buttonStyle(.plain)
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(Theme.slate)
        .disabled(clip == nil)
        .frame(height: 48)
    }

    private func toggle(_ icon: String, _ label: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .foregroundStyle(on ? Theme.accentInk : Theme.silver)
                .frame(width: 26, height: 26)
                .background(Circle().fill(on ? Theme.accent : .clear))
                .contentShape(Circle())
        }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(on ? "On" : "Off")
        .animation(Theme.Motion.micro, value: on)
    }

    /// Window-wide producer shortcuts (no visible chrome).
    private var shortcuts: some View {
        ZStack {
            Button("") { queue.pickFiles() }.keyboardShortcut("o", modifiers: .command)
            key(.space) { playback.toggle() }
            key("l") { playback.toggleLoop() }
            key("b") { playback.jumpToDrop() }
            key("m") { playback.toggleMonitor() }
            key("f") { playback.toggleFX() }
            key(.leftArrow) { playback.stepFrame(-1) }
            key(.rightArrow) { playback.stepFrame(1) }
            key(.leftArrow, .shift) { playback.stepBeat(-1) }
            key(.rightArrow, .shift) { playback.stepBeat(1) }
        }
        .opacity(0)
        .allowsHitTesting(false)
        .animation(Theme.Motion.short, value: playback.looping)
    }

    private func key(_ k: KeyEquivalent, _ mods: EventModifiers = [], action: @escaping () -> Void) -> some View {
        Button("", action: action).keyboardShortcut(k, modifiers: mods).disabled(queue.selected == nil || playback.typing)
    }
}
