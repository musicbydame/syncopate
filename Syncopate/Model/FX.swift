import CoreImage
import Foundation

/// Beat-synced looks in the style of short-form edits (black flash, shake, zoom punch, flash, RGB split, mirror beats,
/// color on the drop, VHS). One pure function of time, so preview and export render the same frame.
enum FX: String, Codable, CaseIterable, Sendable, Hashable {
    case blackFlash, shake, zoom, flash, rgb, mirror, colorDrop, vhs

    var title: String {
        switch self {
        case .blackFlash: "Black flash"
        case .zoom: "Zoom punch"
        case .flash: "White flash"
        case .shake: "Shake"
        case .rgb: "RGB split"
        case .mirror: "Mirror beats"
        case .colorDrop: "Color on drop"
        case .vhs: "VHS grain"
        }
    }

    var help: String {
        switch self {
        case .blackFlash: "Cuts to black on every beat, then snaps back"
        case .zoom: "Punches in on every beat"
        case .flash: "White hit on every beat"
        case .shake: "Hard handheld jolt with motion blur on every beat"
        case .rgb: "Glitchy color split on every beat"
        case .mirror: "Flips the frame every other beat"
        case .colorDrop: "Black & white until the drop, then full color"
        case .vhs: "Film grain and a softer, faded tape look"
        }
    }

    /// Beat effects need a beat grid (a linked master); the drop effect needs a detected drop.
    static let needsBeats: Set<FX> = [.blackFlash, .zoom, .flash, .shake, .rgb, .mirror]

    struct Timing: Sendable {
        var beats: [Double]
        var drop: Double?
        var fromDrop: Bool
    }

    static func render(_ image: CIImage, t: Double, fx: Set<FX>, timing: Timing) -> CIImage {
        guard !fx.isEmpty else { return image }
        let extent = image.extent
        let w = extent.width, center = CGPoint(x: extent.midX, y: extent.midY)
        // Beat pulse: 1 on the beat, decaying over ~100 ms; 0 before the drop when "from the drop" is on.
        let live = !timing.fromDrop || timing.drop.map { t >= $0 - 0.01 } ?? true
        let i = timing.beats.lastIndex { $0 <= t + 0.005 }
        let age = i.map { t - timing.beats[$0] } ?? .infinity
        let pulse = live ? exp(-age / 0.1) : 0

        var img = image
        // Geometry first, on a clamped image so moved edges never show black.
        var g = CGAffineTransform.identity
        if fx.contains(.mirror), live, let i, i % 2 == 1 {
            g = g.translatedBy(x: center.x, y: 0).scaledBy(x: -1, y: 1).translatedBy(x: -center.x, y: 0)
        }
        if fx.contains(.zoom), pulse > 0.01 {
            let s = 1 + 0.12 * pulse
            g = g.translatedBy(x: center.x, y: center.y).scaledBy(x: s, y: s).translatedBy(x: -center.x, y: -center.y)
        }
        // Shake: a new random offset every 1/30 s for ~250 ms, decaying, zoomed in so the edges never show.
        // Seeded by beat and step (not a live RNG), so preview and export shake identically.
        var jolt = CGVector.zero
        if fx.contains(.shake), live, let i, age < 0.25 {
            let k = exp(-age / 0.08), step = Double(Int(age * 30))
            func rnd(_ x: Double) -> Double { let v = sin(x) * 43758.5453; return (v - v.rounded(.down)) * 2 - 1 }
            jolt = CGVector(dx: rnd(Double(i) * 12.9898 + step * 78.233) * 0.045 * w * k,
                            dy: rnd(Double(i) * 39.3467 + step * 11.135) * 0.045 * w * k)
            let s = 1 + 0.1 * k
            g = g.translatedBy(x: center.x, y: center.y).scaledBy(x: s, y: s).translatedBy(x: -center.x, y: -center.y)
                .translatedBy(x: jolt.dx, y: jolt.dy)
        }
        if g != .identity { img = img.clampedToExtent().transformed(by: g).cropped(to: extent) }
        let blur = hypot(jolt.dx, jolt.dy) * 0.5
        if blur > 1 {
            img = img.clampedToExtent()
                .applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: blur, kCIInputAngleKey: atan2(jolt.dy, jolt.dx)])
                .cropped(to: extent)
        }

        if fx.contains(.rgb), pulse > 0.02 {
            let d = 0.012 * w * pulse
            func channel(_ r: CGFloat, _ gr: CGFloat, _ b: CGFloat, dx: CGFloat) -> CIImage {
                img.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: gr, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                ]).clampedToExtent().transformed(by: CGAffineTransform(translationX: dx, y: 0)).cropped(to: extent)
            }
            img = channel(1, 0, 0, dx: d)
                .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: channel(0, 1, 0, dx: 0)])
                .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: channel(0, 0, 1, dx: -d)])
        }

        if fx.contains(.colorDrop), let drop = timing.drop {
            // Desaturated before the drop, snapping to full color over 150 ms on it.
            let sat = min(max((t - drop) / 0.15, 0), 1)
            if sat < 1 { img = img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: sat]) }
        }

        if fx.contains(.flash), pulse > 0.01 {
            // A white overlay, not exposure: exposure only multiplies, so dark or saturated footage barely flashed.
            img = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 0.8 * pulse * pulse)).cropped(to: extent).composited(over: img)
        }

        if fx.contains(.blackFlash), live, age < 0.15 {
            // Solid black for ~2 frames, then back over ~100 ms.
            let a = age < 0.05 ? 1 : 1 - (age - 0.05) / 0.1
            img = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: a)).cropped(to: extent).composited(over: img)
        }

        if fx.contains(.vhs) {
            // Grain moves every frame (offset by time), slight blur and lower saturation. No contrast cut: in linear light it grays the blacks.
            let grain = CIFilter(name: "CIRandomGenerator")!.outputImage!
                .transformed(by: CGAffineTransform(translationX: CGFloat((t * 997).truncatingRemainder(dividingBy: 512)),
                                                   y: CGFloat((t * 613).truncatingRemainder(dividingBy: 512))))
                .applyingFilter("CIColorMatrix", parameters: [
                    // Mono noise centered on 0 (±0.035), added in float so it darkens as well as lightens.
                    "inputRVector": CIVector(x: 0.07, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0.07, y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0.07, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: -0.035, y: -0.035, z: -0.035, w: 0),
                ])
                .cropped(to: extent)
            img = img
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.8])
                .clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: w / 1080 * 1.2])
                .cropped(to: extent)
                .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: grain])
        }
        return img
    }
}
