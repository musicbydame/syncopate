import SwiftUI

/// FX tab: CapCut-style beat & look FX, each a switch with intensity and rate controls. `F` bypasses all in preview.
struct FXInspectorView: View {
    @Environment(DropQueue.self) private var queue
    var clip: Clip

    private var hasBeats: Bool { !(clip.analysis?.grid?.beats.isEmpty ?? true) }
    private var hasDrop: Bool { clip.analysis?.grid?.drop != nil }
    private var edit: ClipEdit { clip.edit }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            tuningCard
            ForEach(FX.Category.allCases, id: \.self) { cat in
                VStack(alignment: .leading, spacing: 12) {
                    Text(cat.rawValue.uppercased())
                        .font(Theme.Fonts.mono(10.5, weight: .medium))
                        .foregroundStyle(Theme.faint)
                        .tracking(0.8)
                    ForEach(FX.allCases.filter { $0.category == cat }, id: \.self) { fx in
                        let available = fx == .colorDrop ? hasDrop : true
                        row(fx.title, fx.help, on: Binding(
                            get: { edit.fx.contains(fx) },
                            set: { on in queue.updateEdit(clip.id) { if on { $0.fx.insert(fx) } else { $0.fx.remove(fx) } } }))
                            .disabled(!available)
                            .opacity(available ? 1 : 0.4)
                    }
                }
            }
            Divider().overlay(Theme.line)
            row("Start at the drop", hasDrop ? "Beat FX stay off until the drop hits" : "No drop detected in this clip",
                on: Binding(get: { edit.fxFromDrop }, set: { v in queue.updateEdit(clip.id) { $0.fxFromDrop = v } }))
                .disabled(!hasDrop)
                .opacity(hasDrop ? 1 : 0.4)
        }
    }

    private var tuningCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(hasBeats ? "Locked to master beat grid" : "Running at 128 BPM (link master to lock)")
                    .font(Theme.Fonts.body(11.5)).foregroundStyle(Theme.muted)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !edit.fx.isEmpty {
                    MiniPillButton(title: "Clear", warning: true) {
                        queue.updateEdit(clip.id) { $0.fx = [] }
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
                Text("\(Int((edit.fxIntensity * 100).rounded()))%")
                    .font(Theme.Fonts.mono(12)).foregroundStyle(Theme.muted).frame(width: 40, alignment: .trailing)
            }
            HStack {
                Text("Rate").font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted)
                Spacer()
                GlassSegmentBar(options: [(0.5, "½×"), (1.0, "1×"), (2.0, "2×")], selection: Binding(
                    get: { edit.fxSpeed },
                    set: { v in queue.updateEdit(clip.id) { $0.fxSpeed = v } }))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.surface2))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line))
    }

    private func row(_ title: String, _ help: String, on: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Fonts.medium(13.5)).foregroundStyle(Theme.slate)
                Text(help).font(Theme.Fonts.body(12)).foregroundStyle(Theme.faint)
            }
            Spacer(minLength: 8)
            GlassSwitch(isOn: on)
        }
    }
}
