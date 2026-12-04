import SwiftUI

/// Adaptive Sunset Editorial palette aliases kept under `Glass` so every view shares one system.
enum Glass {
    static let obsidian = Theme.obsidian
    static let slate = Theme.slate
    static let silver = Theme.silver
    static let muted = Theme.muted
    static let faint = Theme.faint
    static let violet300 = Theme.music
    static let violet = Theme.violet
    static let coral = Theme.coral
    static let coral300 = Theme.audience
    static let amber = Theme.amber
    static let amber300 = Theme.business
    static let stroke = Theme.line2
    static let hairline = Theme.line

    struct Room: View {
        var body: some View {
            Theme.sunset
        }
    }

    static func panelFill(_ r: CGFloat = 4) -> some View {
        RoundedRectangle(cornerRadius: min(r, 4), style: .continuous)
            .fill(Theme.surface.opacity(0.76))
            .overlay(
                RoundedRectangle(cornerRadius: min(r, 4), style: .continuous)
                    .strokeBorder(Theme.line2, lineWidth: 1)
            )
    }
}
