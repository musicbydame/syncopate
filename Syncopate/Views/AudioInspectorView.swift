import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Audio tab: master link, sync fine-tune, camera blend, loudness. 2–3 controls per group.
struct AudioInspectorView: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    @AppStorage(Prefs.studioBlend) private var studioBlend = 0.0
    @AppStorage(Prefs.clubBlend) private var clubBlend = 0.15
    @AppStorage(Prefs.autoSync) private var autoSync = true
    @AppStorage(Prefs.syncConfidence) private var syncConfidence = Prefs.defaultSyncConfidence
    @AppStorage(Prefs.mastersFolder) private var mastersFolder = Prefs.defaultMastersFolder
    var clip: Clip
    @State private var dropTargeted = false

    private var a: ClipAnalysis? { clip.analysis }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            syncMode
            masterCard
            if clip.isLinked { fineTune }
            mixGroup
            if clip.isLinked { loudnessGroup }
        }
        .animation(Theme.Motion.enter, value: clip.isLinked)
    }

    // MARK: Sync mode

    private var syncMode: some View {
        HStack {
            label("Sync")
            Spacer()
            EditorSegments(options: [(true, "Auto sync"), (false, "Free edit")], selection: $autoSync)
                .accessibilityLabel("Sync")
        }
        .onChange(of: autoSync) { _, auto in
            // Back to Auto: re-align this clip, dropping the hand placement.
            if auto, let path = a?.masterPath { queue.link(master: URL(fileURLWithPath: path), to: clip.id) }
        }
    }

    // MARK: Master

    private var masterCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "waveform").foregroundStyle(clip.isLinked ? Theme.music : Theme.muted).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(a?.masterPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "No audio file linked")
                        .font(Theme.Fonts.medium(13.5)).foregroundStyle(Theme.slate)
                        .lineLimit(1).truncationMode(.middle)
                    if !subline.isEmpty {
                        Text(subline).font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 4)
                GlassChip(chipText, tone: clip.isLinked ? .mint : (clip.status == .processing ? .amber : .neutral))
                    .contentTransition(.opacity)
            }
            syncError
            HStack {
                Spacer()
                EditorButton(title: clip.isLinked ? "Swap…" : "Choose audio file…") { queue.pickMaster(for: clip.id) }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 2).fill(dropTargeted ? Theme.accentTint : Theme.surface2))
        .overlay(RoundedRectangle(cornerRadius: 2)
            .strokeBorder(dropTargeted ? Theme.accent : Theme.line, style: StrokeStyle(lineWidth: 1, dash: dropTargeted ? [4, 3] : [])))
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { AudioSyncEngine.audioExtensions.contains($0.pathExtension.lowercased()) }) else { return false }
            queue.link(master: url, to: clip.id)
            return true
        } isTargeted: { t in withAnimation(Theme.Motion.micro) { dropTargeted = t } }
    }

    private var subline: String {
        var parts: [String] = []
        if let bpm = a?.grid?.bpm { parts.append(String(format: "%.1f BPM", bpm)) }
        if clip.isLinked, let c = a?.confidence, c > 0 { parts.append("match \(Int(c * 100))%") }
        if clip.status == .processing { parts.append("analyzing…") }
        return parts.joined(separator: " · ")
    }

    private var chipText: String {
        if clip.isLinked {
            if autoSync && a?.confidence == 0 { return "Unaligned" }
            return autoSync ? String(format: "Synced · %.1f ms", clip.edit.nudge * 1000)
                            : String(format: "Free · %+.2f s", (a?.offset ?? 0) + clip.edit.nudge)
        }
        return clip.status == .processing ? "Syncing" : "Unlinked"
    }

    @ViewBuilder private var syncError: some View {
        if queue.failedLinks.contains(clip.id) {
            ErrorFix("Couldn’t read that audio file.", fix: "Choose file…") { queue.pickMaster(for: clip.id) }
        } else if let path = a?.masterPath, !FileManager.default.fileExists(atPath: path) {
            ErrorFix("Audio file missing.", fix: "Choose audio file…") { queue.pickMaster(for: clip.id) }
        } else if clip.isLinked, autoSync, let c = a?.confidence, c < syncConfidence {
            ErrorFix("Weak match.", fix: "Free edit") { autoSync = false }
        } else if !clip.isLinked, autoSync, clip.status != .processing, !FileManager.default.fileExists(atPath: mastersFolder) {
            ErrorFix("Audio files folder missing.", fix: "Choose folder…") {
                if let p = NSOpenPanel.folder(at: Prefs.home) { mastersFolder = p; queue.resync(clip.id) }
            }
        }
    }

    // MARK: Fine-tune

    private var fineTune: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                label("Offset")
                Spacer()
                Text(String(format: "%+.2f ms", ((a?.offset ?? 0) + clip.edit.nudge) * 1000))
                    .font(Theme.Fonts.mono(13, weight: .medium)).foregroundStyle(Theme.slate)
                    .contentTransition(.numericText())
            }
            HStack(spacing: 6) {
                let frame = 1 / (clip.fps ?? 30)
                nudge("−1f", -frame); nudge("−1ms", -0.001); nudge("+1ms", 0.001); nudge("+1f", frame)
                Spacer()
                if clip.edit.nudge != 0 { EditorButton(title: "Reset") { setNudge(0) } }
            }
            TransientView(camera: a?.transientCamera ?? [], master: a?.transientMaster ?? [], nudge: clip.edit.nudge)
                .frame(height: 54)
                .accessibilityHidden(true)  // visual twin of the Offset value above
        }
    }

    private func nudge(_ title: String, _ delta: Double) -> some View {
        EditorButton(title: title) { setNudge(clip.edit.nudge + delta) }
            .iconLabel("Nudge \(delta < 0 ? "back" : "forward") 1 \(title.hasSuffix("ms") ? "ms" : "frame")")
    }

    private func setNudge(_ v: Double) {
        withAnimation(Theme.Motion.short) { queue.updateEdit(clip.id) { $0.nudge = (v * 1e6).rounded() / 1e6 } }
    }

    // MARK: Mix

    private var mixGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                label("Camera mic")
                Spacer()
                EditorSegments(options: [("studio", "Studio"), ("club", "Club")], selection: Binding(
                    get: { abs(clip.edit.blend - studioBlend) <= abs(clip.edit.blend - clubBlend) ? "studio" : "club" },
                    set: { v in queue.updateEdit(clip.id) { $0.blend = (v == "studio" ? studioBlend : clubBlend) } }))
                    .accessibilityLabel("Camera mic")
            }
            HStack(spacing: 10) {
                EditorSlider(value: Binding(get: { clip.edit.blend }, set: { v in queue.updateEdit(clip.id, persist: false) { $0.blend = v } }),
                       in: 0...0.5) { editing in if !editing { queue.updateEdit(clip.id) { _ in } } }
                    .tint(Theme.accent)
                    .disabled(!clip.isLinked)
                    .accessibilityLabel("Camera mic blend")
                Text("\(Int((clip.edit.blend * 100).rounded()))%")
                    .font(Theme.Fonts.mono(12.5)).foregroundStyle(Theme.muted).frame(width: 36, alignment: .trailing)
            }
            if clip.edit.blend > 0 && clip.isLinked {
                GlassChip("HPF 250 Hz", tone: .violet).transition(.opacity)
            }
        }
        .animation(Theme.Motion.short, value: clip.edit.blend > 0)
    }

    // MARK: Loudness

    private var loudnessGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                label("Loudness")
                Spacer()
                EditorSegments(options: [("-14", "−14 LUFS"), ("-12", "−12"), ("raw", "Raw")], selection: Binding(
                    get: { clip.edit.loudness }, set: { v in queue.updateEdit(clip.id) { $0.loudness = v } }))
                    .accessibilityLabel("Loudness")
            }
            HStack {
                label("Ceiling")
                Spacer()
                EditorSegments(options: [(-1.0, "−1.0 dBTP"), (-1.5, "−1.5")], selection: Binding(
                    get: { clip.edit.truePeak }, set: { v in queue.updateEdit(clip.id) { $0.truePeak = v } }))
                    .accessibilityLabel("Ceiling")
            }
            HStack(spacing: 8) {
                if let lufs = a?.lufs, let tp = a?.truePeak {
                    GlassChip(String(format: "%.1f LUFS · %.1f dBTP", lufs, tp))
                    if let g = playback.masterGainDB { GlassChip(String(format: "%+.1f dB", g), tone: .violet) }
                } else {
                    Text("Measuring…").font(Theme.Fonts.body(12)).foregroundStyle(Theme.faint)
                }
            }
        }
    }

    private func label(_ s: String) -> some View {
        Text(s).font(Theme.Fonts.body(13)).foregroundStyle(Theme.muted)
    }
}

/// Zoomed ±10 ms around the strongest transient: master (violet) vs camera (pink, shifted by the nudge).
private struct TransientView: View {
    var camera: [Float]
    var master: [Float]
    var nudge: Double
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            let half = master.count / 2, span = 480  // ±10 ms at 48 kHz
            ctx.fill(Path(CGRect(x: size.width / 2, y: 0, width: 1, height: size.height)),
                     with: .color(Theme.resolve(Theme.line2, for: scheme)))
            guard half > span else { return }
            let shift = Int((nudge * 48000).rounded())
            func draw(_ x: [Float], offset: Int, color: Color) {
                var p = Path()
                for k in stride(from: -span, through: span, by: 2) {
                    let i = half + k + offset
                    guard i >= 0, i < x.count else { continue }
                    let pt = CGPoint(x: CGFloat(k + span) / CGFloat(2 * span) * size.width,
                                     y: size.height / 2 - CGFloat(x[i]) * size.height * 0.45)
                    p.isEmpty ? p.move(to: pt) : p.addLine(to: pt)
                }
                ctx.stroke(p, with: .color(color), lineWidth: 1.2)
            }
            draw(master, offset: 0, color: Theme.resolve(Theme.music, for: scheme))
            draw(camera, offset: -shift, color: Theme.resolve(Theme.audience, for: scheme).opacity(0.85))
        }
        .background(RoundedRectangle(cornerRadius: 2).fill(Theme.surface3))
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}
