import CoreImage
import SwiftUI

/// FX tab: CapCut / TikTok-style visual FX gallery with live stock-footage previews.
/// Hover any tile to preview, drag onto the timeline (or click) to drop a timed FX span, then drag its edges to resize.
struct FXInspectorView: View {
    @Environment(DropQueue.self) private var queue
    @Environment(Playback.self) private var playback
    var clip: Clip

    private var hasBeats: Bool { !(clip.analysis?.grid?.beats.isEmpty ?? true) }
    private var hasDrop: Bool { clip.analysis?.grid?.drop != nil }
    private var edit: ClipEdit { clip.edit }
    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            tuningCard
            ForEach(FX.Category.allCases, id: \.self) { cat in
                VStack(alignment: .leading, spacing: 8) {
                    Text(cat.rawValue.uppercased())
                        .font(Theme.Fonts.mono(10.5, weight: .medium))
                        .foregroundStyle(Theme.faint)
                        .tracking(0.8)
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(FX.allCases.filter { $0.category == cat }, id: \.self) { fx in
                            let available = fx == .colorDrop ? hasDrop : true
                            let count = edit.fxClips.filter { $0.fx == fx }.count
                            FXPreviewTile(fx: fx, intensity: edit.fxIntensity, speed: edit.fxSpeed, count: count) {
                                queue.addFXClip(fx, to: clip.id, at: playback.time)
                            }
                            .disabled(!available)
                            .opacity(available ? 1 : 0.4)
                        }
                    }
                }
            }
            if !edit.fxClips.isEmpty {
                Divider().overlay(Theme.line)
                activeList
            }
        }
    }

    private var tuningCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !edit.fxClips.isEmpty || !edit.fx.isEmpty {
                HStack {
                    Spacer()
                    MiniPillButton(title: "Clear all", warning: true) {
                        queue.updateEdit(clip.id) { $0.fxClips = []; $0.fx = [] }
                    }
                }
            }
            HStack(spacing: 10) {
                Text("Intensity").font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                Slider(value: Binding(
                    get: { edit.fxIntensity },
                    set: { v in queue.updateEdit(clip.id, persist: false) { $0.fxIntensity = v } }),
                       in: 0.25...1.5) { editing in if !editing { queue.updateEdit(clip.id) { _ in } } }
                    .tint(Theme.accent)
                    .accessibilityLabel("Intensity")
                Text("\(Int((edit.fxIntensity * 100).rounded()))%")
                    .font(Theme.Fonts.mono(12)).foregroundStyle(Theme.muted).frame(width: 40, alignment: .trailing)
            }
            HStack {
                Text("Rate").font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                Spacer()
                GlassSegmentBar(options: [(0.5, "½×"), (1.0, "1×"), (2.0, "2×")], selection: Binding(
                    get: { edit.fxSpeed },
                    set: { v in queue.updateEdit(clip.id) { $0.fxSpeed = v } }))
                    .accessibilityLabel("Rate")
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.surface2))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line))
    }

    private var activeList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("APPLIED (\(edit.fxClips.count))")
                .font(Theme.Fonts.mono(10.5, weight: .medium)).foregroundStyle(Theme.faint).tracking(0.8)
            ForEach(edit.fxClips) { item in
                HStack(spacing: 8) {
                    Button { playback.seek(item.start) } label: {
                        HStack(spacing: 6) {
                            Text(item.fx.title).font(Theme.Fonts.medium(12)).foregroundStyle(Theme.slate)
                            Text("\(Timecode.short(item.start))–\(Timecode.short(item.end))")
                                .font(Theme.Fonts.mono(10.5)).foregroundStyle(Theme.muted)
                        }
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button {
                        queue.updateEdit(clip.id) { $0.fxClips.removeAll { $0.id == item.id } }
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.faint)
                    }
                    .buttonStyle(.plain).iconLabel("Remove \(item.fx.title)")
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 5).fill(Theme.surface2))
            }
        }
    }
}

/// Visual FX tile with stylized stock-footage preview (animates live on hover), draggable onto timelines or clickable to add.
struct FXPreviewTile: View {
    var fx: FX
    var intensity: Double = 0.75
    var speed: Double = 1.0
    var count: Int = 0
    var onAdd: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    private static let ci = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    var body: some View {
        Button(action: onAdd) {
            VStack(alignment: .leading, spacing: 5) {
                ZStack(alignment: .topTrailing) {
                    if hovering && !reduceMotion {
                        SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { ctx in
                            let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4.0)
                            previewImage(t: t)
                        }
                    } else {
                        previewImage(t: 0.04)
                    }
                    if count > 0 {
                        Text("×\(count)")
                            .font(Theme.Fonts.mono(10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Capsule().fill(Theme.accent))
                            .padding(5)
                    }
                }
                .frame(height: 66)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(hovering ? Theme.accent : (count > 0 ? Theme.violet : Theme.line), lineWidth: hovering || count > 0 ? 1.5 : 1))
                Text(fx.title)
                    .font(Theme.Fonts.medium(11.5))
                    .foregroundStyle(hovering ? Theme.slate : Theme.silver)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Add \(fx.title)")
        .accessibilityValue(count > 0 ? "\(count) applied" : "")
        .onHover { h in withAnimation(Theme.Motion.micro) { hovering = h } }
        .draggable(fx.dragPayload)
        .help(fx.help)
    }

    @ViewBuilder private func previewImage(t: Double) -> some View {
        let timing = FX.Timing(beats: [], drop: 0.5, fromDrop: false, intensity: intensity, speed: speed)
        let out = FX.render(FX.stockPreviewImage, t: t, fx: [fx], timing: timing)
        if let cg = Self.ci.createCGImage(out, from: FX.stockPreviewImage.extent) {
            Image(decorative: cg, scale: 1).resizable().scaledToFill()
        } else {
            Color.black
        }
    }
}
