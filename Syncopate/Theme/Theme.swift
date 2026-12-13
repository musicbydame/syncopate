import AppKit
import SwiftUI

/// Solid workspace surfaces, with separate semantic colors for media and status.
enum Theme {
    /// Resolves to `light` in Aqua / Light Mode and `dark` in Dark Aqua / Dark Mode (zero-allocation per draw).
    static func adaptive(light: UInt32, dark: UInt32, lightOpacity: Double = 1, darkOpacity: Double = 1) -> Color {
        let lightNS = NSColor(
            srgbRed: CGFloat((light >> 16) & 0xFF) / 255,
            green: CGFloat((light >> 8) & 0xFF) / 255,
            blue: CGFloat(light & 0xFF) / 255,
            alpha: CGFloat(lightOpacity)
        )
        let darkNS = NSColor(
            srgbRed: CGFloat((dark >> 16) & 0xFF) / 255,
            green: CGFloat((dark >> 8) & 0xFF) / 255,
            blue: CGFloat(dark & 0xFF) / 255,
            alpha: CGFloat(darkOpacity)
        )
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? lightNS : darkNS
        })
    }

    /// Resolves any adaptive SwiftUI Color to a concrete, static sRGB Color for the given ColorScheme.
    /// Guarantees `Canvas` / `GraphicsContext` and Swift Charts never read a stale `NSAppearance.currentDrawing()`.
    static func resolve(_ color: Color, for scheme: ColorScheme) -> Color {
        let appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        let resolveBlock = {
            if let srgb = NSColor(color).usingColorSpace(.sRGB) {
                srgb.getRed(&r, green: &g, blue: &b, alpha: &a)
            }
        }
        if let appearance {
            appearance.performAsCurrentDrawingAppearance(resolveBlock)
        } else {
            resolveBlock()
        }
        return Color(.sRGB, red: Double(r), green: Double(g), blue: Double(b), opacity: Double(a))
    }

    // Blue marks active controls and selections in every workspace.
    static let accent = adaptive(light: 0x0956AE, dark: 0x78BCFF)
    static let accentInk = adaptive(light: 0xFFFFFF, dark: 0x0C1927)
    static let accentTint = adaptive(light: 0xDBEBFC, dark: 0x203A54)

    static let obsidian = adaptive(light: 0xC4C8CE, dark: 0x101113)
    static let surface = adaptive(light: 0xF4F5F6, dark: 0x1D1F22)
    static let surface2 = adaptive(light: 0xFFFFFF, dark: 0x282B2F)
    static let surface3 = adaptive(light: 0xE8EBEE, dark: 0x151719)
    static let hover = adaptive(light: 0xDCE1E7, dark: 0x35393F)
    static let line = adaptive(light: 0xD0D4D9, dark: 0x34373B)
    static let line2 = adaptive(light: 0xB5BBC3, dark: 0x474C53)
    static let track = adaptive(light: 0xDDE1E6, dark: 0x30343A)
    static let dotOff = line
    static let sidebar = surface3
    static let panel = surface

    static let slate = adaptive(light: 0x16191D, dark: 0xF2F4F6)
    static let silver = adaptive(light: 0x333A43, dark: 0xD5D9DF)
    static let muted = adaptive(light: 0x454D57, dark: 0xBBC1C9)
    static let faint = adaptive(light: 0x505965, dark: 0xA4ACB6)

    static let audience = adaptive(light: 0x0066AC, dark: 0x60CBF1)
    static let music = adaptive(light: 0x5D42AA, dark: 0xB4A4EF)
    static let live = accent
    static let business = adaptive(light: 0x825100, dark: 0xF5C04A)

    // Accents & semantic colors (mapped cleanly for Light + Dark legibility)
    static let violet = adaptive(light: 0x4622BC, dark: 0x9986D8)
    static let violet300 = music
    static let violet200 = adaptive(light: 0x5E3FD6, dark: 0xB8A6FF)
    static let violet400 = adaptive(light: 0x4622BC, dark: 0x8B75FF)
    static let violet700 = adaptive(light: 0x341894, dark: 0x341894)
    static let violet900 = adaptive(light: 0xE8E4FA, dark: 0x1B1442)
    static let coral = accent
    static let coral300 = audience
    static let coral900 = accentTint
    static let red = adaptive(light: 0xAB2626, dark: 0xFF8989)
    static let amber = adaptive(light: 0x9A6300, dark: 0xF5C04A)
    static let amber300 = business
    static let amber900 = adaptive(light: 0xF5EBD6, dark: 0x33220A)
    static let mint = adaptive(light: 0x06685F, dark: 0x38D9C0)
    static let mint300 = adaptive(light: 0x06685F, dark: 0x6EE7B7)

    // Older aliases kept so every view and widget maps cleanly
    static let gunmetal = surface
    static let cotton = slate
    static let ink2 = silver
    static let steel = muted
    static let ruby = red
    static let gold = amber

    // Platform marks
    static let spotify = coral300
    static let soundcloud = violet300
    static let apple = coral300
    static let hypeddit = amber

    enum Fonts {
        // SF Pro Condensed, the logo wordmark's face (RootView `Wordmark`).
        static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .bold).width(.condensed) }
        static func serif(_ size: CGFloat) -> Font { body(size) }
        static func body(_ size: CGFloat = 14) -> Font { .system(size: size).width(.condensed) }
        static func medium(_ size: CGFloat = 14) -> Font { .system(size: size, weight: .medium).width(.condensed) }
        static func mono(_ size: CGFloat = 12, weight: Font.Weight = .regular) -> Font {
            .system(size: size, weight: weight).width(.condensed).monospacedDigit()
        }
    }

    /// UI motion tokens. With Reduce Motion on they are nil, so every caller changes state instantly.
    /// Read per use (not cached) so toggling the setting applies without a relaunch. The playhead never goes through these.
    enum Motion {
        static var micro: Animation? { curve(0.12) }
        static var short: Animation? { curve(0.20) }
        static var enter: Animation? { curve(0.28) }
        static var move: Animation? { curve(0.28) }
        static var draw: Animation? { curve(0.55) }
        static var glide: Animation? { reduced ? nil : .smooth(duration: 0.12) }

        private static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        private static func curve(_ duration: Double) -> Animation? {
            reduced ? nil : .timingCurve(0.2, 0, 0, 1, duration: duration)
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

enum Fmt {
    static func compact(_ v: Int?) -> String {
        guard let v else { return "—" }
        let d = Double(v)
        switch abs(d) {
        case 1_000_000...: return String(format: "%.1fM", d / 1_000_000)
        case 10_000...: return String(format: "%.1fK", d / 1_000)
        default: return v.formatted(.number)
        }
    }
    static func int(_ v: Int?) -> String { v.map { $0.formatted(.number) } ?? "—" }
    static func money(_ v: Double?) -> String {
        guard let v else { return "—" }
        return v.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }
    static func pct(_ v: Double?, digits: Int = 0) -> String {
        guard let v, v.isFinite else { return "—" }
        return String(format: "%.\(digits)f%%", v * 100)
    }
    static func ago(_ d: Date?) -> String {
        guard let d else { return "never" }
        let r = RelativeDateTimeFormatter()
        r.unitsStyle = .short
        return r.localizedString(for: d, relativeTo: .now)
    }
    static func shortDay(_ d: Date) -> String { d.formatted(.dateTime.month(.abbreviated).day()) }
    static func hour(_ h: Int) -> String { h == 0 ? "12 AM" : h == 12 ? "12 PM" : h > 12 ? "\(h - 12) PM" : "\(h) AM" }
}
