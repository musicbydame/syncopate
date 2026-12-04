import AppKit
import SwiftUI

/// Adaptive Light + Dark Sunset Editorial design tokens (matches the localhost sunset prototype).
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

    // Sunset sky wash (168° diagonal backdrop across the entire window)
    static let skyTop = adaptive(light: 0xDED9ED, dark: 0x211D36)
    static let skyMid = adaptive(light: 0xF0D3E3, dark: 0x392336)
    static let skyLow = adaptive(light: 0xF3DDCE, dark: 0x382A27)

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

    /// The one loud brand surface: primary actions carry the full sunset gradient.
    static var sunsetButton: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: adaptive(light: 0x5B3FD6, dark: 0x7A5CFF), location: 0),
                .init(color: adaptive(light: 0xB0216E, dark: 0xFF5FA2), location: 0.55),
                .init(color: adaptive(light: 0xE8622E, dark: 0xFFA24D), location: 1.0),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    /// Subtle evening sky glow layered over the sidebar in dark mode.
    static var sidebarGlow: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: adaptive(light: 0xDED9ED, dark: 0x4B3BD0, lightOpacity: 0.0, darkOpacity: 0.14), location: 0),
                .init(color: adaptive(light: 0xF0D3E3, dark: 0x96187A, lightOpacity: 0.0, darkOpacity: 0.09), location: 0.55),
                .init(color: adaptive(light: 0xF3DDCE, dark: 0xFF8C46, lightOpacity: 0.0, darkOpacity: 0.07), location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    // Four section / pillar colors (Audience, Music, Live, Business)
    static let audience = adaptive(light: 0xAA296F, dark: 0xFF87C5)
    static let music = adaptive(light: 0x6943A7, dark: 0xBC9DFF)
    static let live = adaptive(light: 0xAD4728, dark: 0xFF9978)
    static let business = adaptive(light: 0x90620B, dark: 0xF1C06B)

    // Primary sunset accent (--green in prototype)
    static let accent = adaptive(light: 0xB0216E, dark: 0xFF6FB5)
    static let accentInk = adaptive(light: 0xFFFFFF, dark: 0x22061A)
    static let accentTint = adaptive(light: 0xF3DCE8, dark: 0x3A1430)

    // Surfaces (--canvas, --side, --panel, --raise, --sunk, --hover, --hair, --hair-strong)
    static let obsidian = adaptive(light: 0xECE6EA, dark: 0x110A18)
    static let sidebar = adaptive(light: 0xE4DCE3, dark: 0x0C0712, lightOpacity: 0.72, darkOpacity: 0.92)
    static let surface = adaptive(light: 0xF5F1F4, dark: 0x191122)
    static let surface2 = adaptive(light: 0xFCFAFB, dark: 0x21172C)
    static let surface3 = adaptive(light: 0xEFE9ED, dark: 0x150E1D)
    static let hover = adaptive(light: 0xE8E0E6, dark: 0x1E1528)
    static let panel = adaptive(light: 0xF5F1F4, dark: 0x191122, lightOpacity: 0.55, darkOpacity: 0.55)
    static let line = adaptive(light: 0xD8CED6, dark: 0x2C2136)
    static let line2 = adaptive(light: 0xC2B6C0, dark: 0x3E2F4C)
    static let track = adaptive(light: 0xDCD2DA, dark: 0x2C2136)
    static let dotOff = adaptive(light: 0xCFC4CD, dark: 0x372A43)

    // Ink (--ink, --muted, --faint)
    static let slate = adaptive(light: 0x160E1A, dark: 0xF2ECF5)
    static let silver = adaptive(light: 0x3B2F42, dark: 0xD8CEE0)
    static let muted = adaptive(light: 0x5E5366, dark: 0xAC9FB7)
    static let faint = adaptive(light: 0x74687E, dark: 0x91849E)

    // Accents & semantic colors (mapped cleanly for Light + Dark legibility)
    static let violet = adaptive(light: 0x5B3FD6, dark: 0x7A5CFF)
    static let violet300 = music
    static let violet200 = adaptive(light: 0x7E57C2, dark: 0xD1BCFF)
    static let violet400 = adaptive(light: 0x6943A7, dark: 0x9B7BFF)
    static let violet700 = adaptive(light: 0x4C1D95, dark: 0x4C1D95)
    static let violet900 = adaptive(light: 0xEFE9F7, dark: 0x221042)
    static let coral = accent
    static let coral300 = audience
    static let coral900 = accentTint
    static let red = adaptive(light: 0xC0391B, dark: 0xFF8A5C)
    static let amber = adaptive(light: 0x8F5A00, dark: 0xF5C04A)
    static let amber300 = business
    static let amber900 = adaptive(light: 0xF5EBD6, dark: 0x33220A)
    static let mint = adaptive(light: 0x0E7F77, dark: 0x3FD0C2)
    static let mint300 = adaptive(light: 0x0E7F77, dark: 0x6EE7B7)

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
        static func display(_ size: CGFloat) -> Font { .custom("ApfelGrotezk-Mittel", size: size) }
        static func serif(_ size: CGFloat) -> Font { .custom("ApfelGrotezk-Regular", size: size) }
        static func body(_ size: CGFloat = 14) -> Font { .custom("ApfelGrotezk-Regular", size: size) }
        static func medium(_ size: CGFloat = 14) -> Font { .custom("ApfelGrotezk-Mittel", size: size) }
        static func mono(_ size: CGFloat = 12, weight: Font.Weight = .regular) -> Font {
            let isHeavy = weight == .medium || weight == .semibold || weight == .bold || weight == .heavy || weight == .black
            return .custom(isHeavy ? "ApfelGrotezk-Mittel" : "ApfelGrotezk-Regular", size: size).monospacedDigit()
        }
    }

    enum Motion {
        static let micro = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.12)
        static let short = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.20)
        static let enter = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.28)
        static let move = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.28)
        static let draw = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.55)
        static let glide = Animation.smooth(duration: 0.12)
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
