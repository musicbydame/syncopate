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

    /// Corner radius scale for liquid glass: controls 8, cards 14, panels 20, pills capsule.
    static let panelRadius: CGFloat = 20

    static func panelFill(_ r: CGFloat = 4) -> some View {
        RoundedRectangle(cornerRadius: min(r, 4), style: .continuous)
            .fill(Theme.surface.opacity(0.76))
            .overlay(
                RoundedRectangle(cornerRadius: min(r, 4), style: .continuous)
                    .strokeBorder(Theme.line2, lineWidth: 1)
            )
    }
}

extension View {
    /// Liquid glass surface: Apple's Liquid Glass on macOS 26+, blurred material with a lit rim on 15.
    /// `tint` keeps dense panels legible over the aurora; `interactive` adds the press/hover lensing.
    @ViewBuilder
    func liquidGlass<S: InsettableShape>(in shape: S, tint: Color? = Theme.surface.opacity(0.35), interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(SwiftUI.Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            background(shape.fill(.ultraThinMaterial))
                .background(shape.fill(tint ?? .clear))
                .overlay(shape.strokeBorder(Glass.rim, lineWidth: 1))
        }
    }
}

extension Glass {
    /// Specular rim: bright where light hits the top-left edge, fading through the sides.
    static let rim = LinearGradient(
        stops: [
            .init(color: .white.opacity(0.45), location: 0),
            .init(color: .white.opacity(0.06), location: 0.35),
            .init(color: .white.opacity(0.03), location: 0.65),
            .init(color: Color(hex: 0xB8DCFF, opacity: 0.25), location: 1),
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
}

extension Glass {
    /// Top-half specular sheen laid over gradient buttons.
    static var shine: some View {
        Capsule()
            .fill(LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0)], startPoint: .top, endPoint: .center))
            .padding(.horizontal, 6).padding(.top, 1)
            .allowsHitTesting(false)
    }

    /// Selected-control lens: a raised, lit capsule (white in light mode, frosted in dark).
    struct Lens: View {
        var body: some View {
            Capsule()
                .fill(Theme.adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightOpacity: 0.92, darkOpacity: 0.14))
                .overlay(Capsule().strokeBorder(Glass.rim, lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
        }
    }
}
