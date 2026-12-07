import SwiftUI

/// FX tab: beat-synced looks, each a switch. `F` bypasses them all in the preview.
struct FXInspectorView: View {
    @Environment(DropQueue.self) private var queue
    var clip: Clip

    private var hasBeats: Bool { !(clip.analysis?.grid?.beats.isEmpty ?? true) }
    private var hasDrop: Bool { clip.analysis?.grid?.drop != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !hasBeats {
                Text("Link a master to unlock the beat FX: they hit on its beat grid.")
                    .font(Theme.Fonts.body(12)).foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(FX.allCases, id: \.self) { fx in
                let available = FX.needsBeats.contains(fx) ? hasBeats : fx == .colorDrop ? hasDrop : true
                row(fx.title, fx.help, on: Binding(
                    get: { clip.edit.fx.contains(fx) },
                    set: { on in queue.updateEdit(clip.id) { if on { $0.fx.insert(fx) } else { $0.fx.remove(fx) } } }))
                    .disabled(!available)
                    .opacity(available ? 1 : 0.4)
            }
            Divider().overlay(Theme.line)
            row("Start at the drop", hasDrop ? "Beat FX stay off until the drop hits" : "No drop detected in this clip",
                on: Binding(get: { clip.edit.fxFromDrop }, set: { v in queue.updateEdit(clip.id) { $0.fxFromDrop = v } }))
                .disabled(!hasDrop)
                .opacity(hasDrop ? 1 : 0.4)
        }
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
