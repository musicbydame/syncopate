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
        return HStack(spacing: 22) {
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
            .frame(width: 170, alignment: .leading)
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
                Rectangle().fill(Theme.line2).frame(width: 1, height: 14)
                Text(Timecode.smpte(clip?.duration, fps: clip?.fps))
                    .foregroundStyle(Theme.muted)
            }
            .font(Theme.Fonts.mono(13, weight: .medium))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Time")
            .accessibilityValue("\(Timecode.smpte(clip == nil ? nil : playback.time, fps: clip?.fps)) of \(Timecode.smpte(clip?.duration, fps: clip?.fps))")
            Spacer()
            HStack(spacing: 8) {
                flag("Loop", on: playback.looping).help("Loop hook (L)")
                flag("Cam", on: playback.monitor == .camera).help("Camera audio (M)")
                flag("FX off", on: playback.fxBypass).help("FX bypass (F)")
            }
            .frame(width: 170, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .buttonStyle(.plain)
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(Theme.slate)
        .disabled(clip == nil)
        .frame(height: 48)
    }

    @ViewBuilder private func flag(_ text: String, on: Bool) -> some View {
        if on {
            Text(text)
                .font(Theme.Fonts.mono(11.5, weight: .medium))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 7).frame(height: 20)
                .background(RoundedRectangle(cornerRadius: 4).fill(Theme.accentTint))
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
    }

    /// Window-wide producer shortcuts (no visible chrome).
    private var shortcuts: some View {
        ZStack {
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
