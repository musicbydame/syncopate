import AppKit
import SwiftUI

/// Adaptive Light + Dark After Hours design tokens (derived from the Syncopate dock icon:
/// `#B8DCFF` ice-blue tile with `#4622BC` -> `#2247E5` -> `#0066BC` mark gradient).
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

    // After Hours sky wash (diagonal backdrop echoing the #B8DCFF icon tile in light, midnight cobalt in dark)
    static let skyTop = adaptive(light: 0xD4E5FA, dark: 0x12122B)
    static let skyMid = adaptive(light: 0xC4DFFC, dark: 0x0E1833)
    static let skyLow = adaptive(light: 0xDCEBFF, dark: 0x0A1C2E)

    static var sunset: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: skyTop, location: 0.04),
                .init(color: skyMid, location: 0.46),
                .init(color: skyMid, location: 0.59),
                .init(color: skyLow, location: 1.0),
            ],
            startPoint: UnitPoint(x: 0.38, y: 0),
            endPoint: UnitPoint(x: 0.62, y: 1)
        )
    }

    /// The one loud brand surface: primary actions carry the icon's After Hours gradient.
    static var sunsetButton: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: adaptive(light: 0x4622BC, dark: 0x5836DC), location: 0),
                .init(color: adaptive(light: 0x2247E5, dark: 0x2D58F0), location: 0.55),
                .init(color: adaptive(light: 0x0066BC, dark: 0x0A76CE), location: 1.0),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    /// Subtle After Hours ambient glow layered over the window canvas.
    static var sidebarGlow: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: adaptive(light: 0xB8DCFF, dark: 0x4622BC, lightOpacity: 0.24, darkOpacity: 0.16), location: 0),
                .init(color: adaptive(light: 0x9EC4F2, dark: 0x2247E5, lightOpacity: 0.14, darkOpacity: 0.11), location: 0.55),
                .init(color: adaptive(light: 0xB8DCFF, dark: 0x0066BC, lightOpacity: 0.08, darkOpacity: 0.08), location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    // Four section / pillar colors (harmonized with After Hours indigo -> cobalt -> cerulean)
    static let audience = adaptive(light: 0x0066BC, dark: 0x38BDF8)
    static let music = adaptive(light: 0x4622BC, dark: 0x8B75FF)
    static let live = adaptive(light: 0x1D4ED8, dark: 0x60A5FA)
    static let business = adaptive(light: 0x9A6300, dark: 0xF5C04A)

    // Primary After Hours cobalt accent
    static let accent = adaptive(light: 0x2247E5, dark: 0x4D7BFF)
    static let accentInk = adaptive(light: 0xFFFFFF, dark: 0xFFFFFF)
    static let accentTint = adaptive(light: 0xD8E8FF, dark: 0x16264F)

    // Surfaces (cool ice-blue neutrals in light mode, midnight cobalt-slate in dark mode)
    static let obsidian = adaptive(light: 0xE2EDF9, dark: 0x0A0E1A)
    static let sidebar = adaptive(light: 0xD9E7F6, dark: 0x070B15, lightOpacity: 0.78, darkOpacity: 0.92)
    static let surface = adaptive(light: 0xF3F7FC, dark: 0x111726)
    static let surface2 = adaptive(light: 0xFAFDFE, dark: 0x172033)
    static let surface3 = adaptive(light: 0xE8F1FA, dark: 0x0D1321)
    static let hover = adaptive(light: 0xDEEAF9, dark: 0x1B253B)
    static let panel = adaptive(light: 0xF3F7FC, dark: 0x111726, lightOpacity: 0.55, darkOpacity: 0.55)
    static let line = adaptive(light: 0xC6D9EE, dark: 0x1E2940)
    static let line2 = adaptive(light: 0x9EC4F2, dark: 0x2C3B5C)
    static let track = adaptive(light: 0xCFE0F3, dark: 0x1E2940)
    static let dotOff = adaptive(light: 0xC0D3EA, dark: 0x25334F)

    // Ink (deep navy-slate in light mode, crisp ice-white in dark mode)
    static let slate = adaptive(light: 0x0D1526, dark: 0xECF2FC)
    static let silver = adaptive(light: 0x2A3854, dark: 0xC8D5EC)
    static let muted = adaptive(light: 0x4C5E7D, dark: 0x8FA2C2)
    static let faint = adaptive(light: 0x586986, dark: 0x7B8CAC)  // ≥4.5:1 on every panel surface and hover

    // Accents & semantic colors (mapped cleanly for Light + Dark legibility)
    static let violet = adaptive(light: 0x4622BC, dark: 0x7A5CFF)
    static let violet300 = music
    static let violet200 = adaptive(light: 0x5E3FD6, dark: 0xB8A6FF)
    static let violet400 = adaptive(light: 0x4622BC, dark: 0x8B75FF)
    static let violet700 = adaptive(light: 0x341894, dark: 0x341894)
    static let violet900 = adaptive(light: 0xE8E4FA, dark: 0x1B1442)
    static let coral = accent
    static let coral300 = audience
    static let coral900 = accentTint
    static let red = adaptive(light: 0xC82E2E, dark: 0xFF6B6B)
    static let amber = adaptive(light: 0x9A6300, dark: 0xF5C04A)
    static let amber300 = business
    static let amber900 = adaptive(light: 0xF5EBD6, dark: 0x33220A)
    static let mint = adaptive(light: 0x0D7A72, dark: 0x38D9C0)
    static let mint300 = adaptive(light: 0x0D7A72, dark: 0x6EE7B7)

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
        static func display(_ size: CGFloat) -> Font { .custom("SpaceGrotesk-Medium", size: size) }
        static func serif(_ size: CGFloat) -> Font { .custom("SpaceGrotesk-Regular", size: size) }
        static func body(_ size: CGFloat = 14) -> Font { .custom("SpaceGrotesk-Regular", size: size) }
        static func medium(_ size: CGFloat = 14) -> Font { .custom("SpaceGrotesk-Medium", size: size) }
        static func mono(_ size: CGFloat = 12, weight: Font.Weight = .regular) -> Font {
            let isHeavy = weight == .medium || weight == .semibold || weight == .bold || weight == .heavy || weight == .black
            return .custom(isHeavy ? "SpaceGrotesk-Medium" : "SpaceGrotesk-Regular", size: size).monospacedDigit()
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
