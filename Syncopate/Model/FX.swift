import CoreImage
import Foundation

/// A timed FX span placed on a clip or timeline (CapCut / TikTok style): drag to move, drag edges to resize.
/// `track` is the FX layer index (`0 = FX1` bottom; higher tracks render on top).
struct FXClip: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var fx: FX
    var track: Int = 0
    var start: Double
    var end: Double
    var intensity: Double = 0.75
    var speed: Double = 1.0

    init(id: UUID = UUID(), fx: FX, track: Int = 0, start: Double, end: Double, intensity: Double = 0.75, speed: Double = 1.0) {
        self.id = id
        self.fx = fx
        self.track = max(0, track)
        self.start = max(0, start)
        self.end = max(self.start + 0.15, end)
        self.intensity = intensity
        self.speed = speed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? d }
        id = v(.id, UUID())
        fx = try c.decode(FX.self, forKey: .fx)
        track = max(0, v(.track, 0))
        start = max(0, try c.decode(Double.self, forKey: .start))
        end = max(start + 0.15, try c.decode(Double.self, forKey: .end))
        intensity = v(.intensity, 0.75)
        speed = v(.speed, 1.0)
    }

    var duration: Double { max(0.1, end - start) }

    func retimed(start s: Double, end e: Double) -> FXClip {
        var copy = self
        copy.start = max(0, s)
        copy.end = max(copy.start + 0.15, e)
        return copy
    }

    /// True when `item` sits on its FX layer without overlapping another FX clip on that layer.
    static func fits(_ item: FXClip, in clips: [FXClip]) -> Bool {
        item.start >= 0 && item.track >= 0 && clips.allSatisfy {
            $0.id == item.id || $0.track != item.track || $0.end <= item.start + 1e-6 || $0.start >= item.end - 1e-6
        }
    }

    /// Places `item` on its requested FX layer or bumps up to the first free FX layer above it.
    static func placed(_ item: FXClip, in clips: [FXClip]) -> FXClip {
        var c = item
        c.start = max(0, c.start)
        c.end = max(c.start + 0.15, c.end)
        c.track = max(0, c.track)
        while !fits(c, in: clips) { c.track += 1 }
        return c
    }

    /// Number of FX rows to show (always at least 1; empty trailing layers collapse automatically).
    static func trackCount(in clips: [FXClip]) -> Int {
        max(1, (clips.map(\.track).max() ?? -1) + 1)
    }
}

/// Beat-synced and continuous looks inspired by CapCut's short-form FX (Black Flash, Shake 1, Rebound Swing,
/// Zoom Punch, Mini Zoom, Camera Flash, RGB Split, Glitch, Mirror Beats, Halo Blur, Play Pendulum, Club Vignette,
/// Color on Drop, VHS Grain). Pure function of time so preview and export match frame-for-frame.
enum FX: String, Codable, CaseIterable, Sendable, Hashable {
    case blackFlash, shake, reboundSwing, zoom, miniZoom, flash, rgb, glitch, mirror
    case haloBlur, playPendulum, vignette, colorDrop, vhs

    enum Category: String, CaseIterable {
        case beat = "Beat & Impact"
        case look = "Look & Motion"
    }

    var category: Category {
        switch self {
        case .blackFlash, .shake, .reboundSwing, .zoom, .miniZoom, .flash, .rgb, .glitch, .mirror: .beat
        case .haloBlur, .playPendulum, .vignette, .colorDrop, .vhs: .look
        }
    }

    var title: String {
        switch self {
        case .blackFlash: "Black flash"
        case .shake: "Shake 1"
        case .reboundSwing: "Rebound swing"
        case .zoom: "Zoom punch"
        case .miniZoom: "Mini zoom"
        case .flash: "Camera flash"
        case .rgb: "RGB split"
        case .glitch: "Glitch"
        case .mirror: "Mirror beats"
        case .haloBlur: "Halo blur"
        case .playPendulum: "Play pendulum"
        case .vignette: "Club vignette"
        case .colorDrop: "Color on drop"
        case .vhs: "VHS grain"
        }
    }

    var help: String {
        switch self {
        case .blackFlash: "Sharp black strobe cut on every beat, snapping straight back"
        case .shake: "CapCut Shake 1: punchy impact jolt, spring bounce, roll and motion blur"
        case .reboundSwing: "Whips into a tilt on the beat and rebounds back to center"
        case .zoom: "Punches in on every beat and settles smoothly"
        case .miniZoom: "Rhythmic breathing zoom locked to the beat"
        case .flash: "Bright camera flash hit on every beat"
        case .rgb: "Chromatic RGB split that snaps back on the beat"
        case .glitch: "Horizontal scanline tear and RGB hit on every beat"
        case .mirror: "Flips the frame horizontally every other beat"
        case .haloBlur: "Dreamy highlight bloom and soft glow"
        case .playPendulum: "Continuous smooth camera sway and subtle tilt"
        case .vignette: "Darkened edges and subtle contrast punch"
        case .colorDrop: "Black & white until the drop, then snaps to full color"
        case .vhs: "Moving film grain, tape softness and subtle color bleed"
        }
    }

    /// Drag-and-drop payload prefix so FX tiles can be dropped onto timelines and video tracks.
    static let dragPrefix = "syncopate-fx:"
    var dragPayload: String { Self.dragPrefix + rawValue }
    static func fromDragPayload(_ s: String) -> FX? {
        guard s.hasPrefix(dragPrefix) else { return nil }
        return FX(rawValue: String(s.dropFirst(dragPrefix.count)))
    }

    /// Renders all timed `FXClip`s active at `t` in ascending FX-layer order (`FX1` bottom → higher layers on top).
    static func render(_ image: CIImage, t: Double, clips: [FXClip], legacyFX: Set<FX> = [], timing: Timing) -> CIImage {
        var out = legacyFX.isEmpty ? image : render(image, t: t, fx: legacyFX, timing: timing)
        let active = clips.enumerated()
            .filter { t >= $0.element.start && t < $0.element.end }
            .sorted { a, b in a.element.track != b.element.track ? a.element.track < b.element.track : a.offset < b.offset }
        for (_, c) in active {
            var local = timing
            local.intensity = c.intensity
            local.speed = c.speed
            // Timed FX clips are explicitly placed by the user, so they shouldn't be gated by `fromDrop`.
            local.fromDrop = false
            out = render(out, t: t, fx: [c.fx], timing: local)
        }
        return out
    }

    /// Stylized stock-footage frame (neon concert stage + spotlights + grid) for live FX preview tiles.
    static let stockPreviewImage: CIImage = {
        let size = CGRect(x: 0, y: 0, width: 240, height: 150)
        // Deep stage backdrop gradient (midnight violet → warm coral horizon)
        let bg = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 120, y: 150),
            "inputColor0": CIColor(red: 0.08, green: 0.05, blue: 0.18, alpha: 1),
            "inputPoint1": CIVector(x: 120, y: 0),
            "inputColor1": CIColor(red: 0.35, green: 0.12, blue: 0.28, alpha: 1),
        ])!.outputImage!.cropped(to: size)
        // Left cyan/mint spotlight
        let spotL = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: 62, y: 98),
            "inputRadius0": 8, "inputRadius1": 75,
            "inputColor0": CIColor(red: 0.25, green: 0.95, blue: 0.85, alpha: 0.95),
            "inputColor1": CIColor(red: 0.25, green: 0.95, blue: 0.85, alpha: 0),
        ])!.outputImage!.cropped(to: size)
        // Right warm coral/gold spotlight
        let spotR = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: 178, y: 88),
            "inputRadius0": 10, "inputRadius1": 80,
            "inputColor0": CIColor(red: 1.0, green: 0.42, blue: 0.32, alpha: 0.95),
            "inputColor1": CIColor(red: 1.0, green: 0.42, blue: 0.32, alpha: 0),
        ])!.outputImage!.cropped(to: size)
        // Crisp center silhouette & geometric stage bars so shakes, mirrors, and glitches read immediately.
        let stageFloor = CIImage(color: CIColor(red: 0.05, green: 0.04, blue: 0.09, alpha: 0.9))
            .cropped(to: CGRect(x: 0, y: 0, width: 240, height: 38))
        let deck = CIImage(color: CIColor(red: 0.92, green: 0.94, blue: 1.0, alpha: 0.92))
            .cropped(to: CGRect(x: 78, y: 38, width: 84, height: 14))
        let person = CIImage(color: CIColor(red: 0.06, green: 0.05, blue: 0.1, alpha: 0.96))
            .cropped(to: CGRect(x: 102, y: 52, width: 36, height: 48))
        let head = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: 120, y: 112),
            "inputRadius0": 12, "inputRadius1": 14,
            "inputColor0": CIColor(red: 0.06, green: 0.05, blue: 0.1, alpha: 0.98),
            "inputColor1": CIColor(red: 0.06, green: 0.05, blue: 0.1, alpha: 0),
        ])!.outputImage!.cropped(to: size)
        let stripeL = CIImage(color: CIColor(red: 0.98, green: 0.85, blue: 0.3, alpha: 0.9))
            .cropped(to: CGRect(x: 24, y: 20, width: 6, height: 110))
        let stripeR = CIImage(color: CIColor(red: 0.55, green: 0.35, blue: 1.0, alpha: 0.9))
            .cropped(to: CGRect(x: 210, y: 20, width: 6, height: 110))
        return head
            .composited(over: person)
            .composited(over: deck)
            .composited(over: stageFloor)
            .composited(over: stripeL)
            .composited(over: stripeR)
            .composited(over: spotR)
            .composited(over: spotL)
            .composited(over: bg)
            .cropped(to: size)
    }()

    /// Effects that trigger on the beat grid (or a synthetic 128 BPM grid when no master is linked).
    static let needsBeats: Set<FX> = [.blackFlash, .shake, .reboundSwing, .zoom, .miniZoom, .flash, .rgb, .glitch, .mirror]

    struct Timing: Sendable, Hashable {
        var beats: [Double]
        var drop: Double?
        var fromDrop: Bool
        var intensity: Double = 0.75
        var speed: Double = 1.0
    }

    /// Computes effective beat index, age since last beat, and phase (0…1) within the beat interval.
    /// When no beat grid exists, falls back to a steady 128 BPM grid scaled by `speed`.
    private static func beatClock(t: Double, timing: Timing) -> (index: Int, age: Double, phase: Double) {
        let speed = max(0.25, timing.speed)
        if !timing.beats.isEmpty {
            // Build effective beats for half-time (0.5x) or double-time (2x).
            let raw = timing.beats
            let beats: [Double]
            if speed <= 0.6 {
                beats = stride(from: 0, to: raw.count, by: 2).map { raw[$0] }
            } else if speed >= 1.5 {
                var doubled: [Double] = []
                doubled.reserveCapacity(raw.count * 2)
                for k in raw.indices {
                    doubled.append(raw[k])
                    if k + 1 < raw.count { doubled.append((raw[k] + raw[k + 1]) * 0.5) }
                }
                beats = doubled
            } else {
                beats = raw
            }
            if let i = beats.lastIndex(where: { $0 <= t + 0.005 }) {
                let age = max(0, t - beats[i])
                let period = i + 1 < beats.count ? max(0.05, beats[i + 1] - beats[i])
                    : (i > 0 ? max(0.05, beats[i] - beats[i - 1]) : 0.46875)
                return (i, age, min(1, age / period))
            }
            return (-1, .infinity, 0)
        }
        // Synthetic 128 BPM grid when unlinked (e.g. free edits or Editor window).
        let period = (60.0 / 128.0) / speed
        let pos = max(0, t) / period
        let i = Int(floor(pos + 0.005))
        let age = max(0, t - Double(i) * period)
        return (i, age, min(1, age / period))
    }

    static func render(_ image: CIImage, t: Double, fx: Set<FX>, timing: Timing) -> CIImage {
        guard !fx.isEmpty else { return image }
        let extent = image.extent
        let w = extent.width, h = extent.height
        let center = CGPoint(x: extent.midX, y: extent.midY)
        let amt = min(max(timing.intensity, 0.1), 1.5)
        let speed = max(0.25, timing.speed)

        let live = !timing.fromDrop || timing.drop.map { t >= $0 - 0.01 } ?? true
        let clock = beatClock(t: t, timing: timing)
        let i = clock.index >= 0 ? clock.index : nil
        let age = clock.age
        let pulse = live && i != nil ? exp(-age / 0.1) : 0

        var img = image
        // Geometry first, on a clamped image so moved/rotated edges never reveal black bars.
        var g = CGAffineTransform.identity

        if fx.contains(.mirror), live, let i, i % 2 == 1 {
            g = g.translatedBy(x: center.x, y: 0).scaledBy(x: -1, y: 1).translatedBy(x: -center.x, y: 0)
        }

        if fx.contains(.playPendulum) {
            let phase = t * 2.2 * speed
            let angle = CGFloat(sin(phase) * 0.032 * amt)
            let dx = CGFloat(sin(phase) * 0.025 * amt) * w
            let dy = CGFloat(cos(phase * 2) * 0.01 * amt) * h
            let s = CGFloat(1 + 0.06 * amt)
            g = g.translatedBy(x: center.x + dx, y: center.y + dy)
                .rotated(by: angle)
                .scaledBy(x: s, y: s)
                .translatedBy(x: -center.x, y: -center.y)
        }

        if fx.contains(.miniZoom), live, i != nil {
            // Smooth rhythmic breathing zoom locked to beat phase.
            let breath = 0.5 - 0.5 * cos(clock.phase * 2 * .pi)
            let s = CGFloat(1 + 0.09 * amt * breath)
            g = g.translatedBy(x: center.x, y: center.y).scaledBy(x: s, y: s).translatedBy(x: -center.x, y: -center.y)
        }

        if fx.contains(.zoom), pulse > 0.01 {
            let s = CGFloat(1 + 0.14 * amt * pulse)
            g = g.translatedBy(x: center.x, y: center.y).scaledBy(x: s, y: s).translatedBy(x: -center.x, y: -center.y)
        }

        // Rebound swing: snappy whip-tilt on the beat with damped spring rebound.
        if fx.contains(.reboundSwing), live, let i, age < 0.35 {
            let dir: Double = i % 2 == 0 ? 1 : -1
            let decay = exp(-age / 0.11)
            let spring = cos(age * 22) * decay
            let angle = CGFloat(dir * 0.065 * amt * spring)
            let dx = CGFloat(dir * 0.04 * amt * spring) * w
            let s = CGFloat(1 + 0.12 * amt * decay)
            g = g.translatedBy(x: center.x + dx, y: center.y)
                .rotated(by: angle)
                .scaledBy(x: s, y: s)
                .translatedBy(x: -center.x, y: -center.y)
        }

        // CapCut Shake 1: hard vertical/horizontal impact + damped spring bounce + slight roll + directional motion blur.
        var jolt = CGVector.zero
        if fx.contains(.shake), live, let i, age < 0.28 {
            let decay = exp(-age / 0.075)
            // Deterministic per-beat sign with fast damped oscillation (CapCut Shake 1 feel).
            let signX: Double = (i % 2 == 0) ? 1 : -1
            let signY: Double = (i % 3 == 0) ? -1 : 1
            let oscX = sin(age * 52 + 0.6) * decay
            let oscY = cos(age * 44) * decay
            let dx = signX * oscX * 0.038 * Double(w) * amt
            let dy = signY * oscY * 0.048 * Double(h) * amt
            let roll = CGFloat(signX * oscX * 0.032 * amt)
            let s = CGFloat(1 + 0.13 * amt * decay)
            jolt = CGVector(dx: dx, dy: dy)
            g = g.translatedBy(x: center.x + CGFloat(dx), y: center.y + CGFloat(dy))
                .rotated(by: roll)
                .scaledBy(x: s, y: s)
                .translatedBy(x: -center.x, y: -center.y)
        }

        if g != .identity { img = img.clampedToExtent().transformed(by: g).cropped(to: extent) }

        let blur = hypot(jolt.dx, jolt.dy) * 0.55
        if blur > 1 {
            img = img.clampedToExtent()
                .applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: blur, kCIInputAngleKey: atan2(jolt.dy, jolt.dx)])
                .cropped(to: extent)
        }

        // Glitch: horizontal scanline band tear + chromatic punch on beats.
        if fx.contains(.glitch), live, let i, age < 0.18 {
            let k = exp(-age / 0.06) * amt
            let shift = CGFloat(0.035 * Double(w) * k) * (i % 2 == 0 ? 1 : -1)
            let bandY = extent.minY + h * CGFloat(((Double(i) * 0.37 + floor(age * 30) * 0.19).truncatingRemainder(dividingBy: 0.72)) + 0.1)
            let bandH = h * 0.14
            let bandRect = CGRect(x: extent.minX, y: bandY, width: w, height: bandH)
            let torn = img.clampedToExtent().transformed(by: CGAffineTransform(translationX: shift, y: 0)).cropped(to: bandRect)
            img = torn.composited(over: img)
        }

        let rgbPulse = fx.contains(.rgb) ? pulse : (fx.contains(.glitch) && live && age < 0.16 ? exp(-age / 0.06) * 0.8 : 0)
        if rgbPulse > 0.02 {
            let d = CGFloat(0.015 * Double(w) * rgbPulse * amt)
            func channel(_ r: CGFloat, _ gr: CGFloat, _ b: CGFloat, dx: CGFloat, dy: CGFloat = 0) -> CIImage {
                img.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: gr, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                ]).clampedToExtent().transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: extent)
            }
            img = channel(1, 0, 0, dx: d, dy: d * 0.15)
                .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: channel(0, 1, 0, dx: 0)])
                .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: channel(0, 0, 1, dx: -d, dy: -d * 0.15)])
        }

        if fx.contains(.haloBlur) {
            let radius = w / 1080 * 18 * CGFloat(amt)
            img = img.clampedToExtent()
                .applyingFilter("CIBloom", parameters: [kCIInputRadiusKey: radius, kCIInputIntensityKey: min(1.0, 0.55 * amt)])
                .cropped(to: extent)
        }

        if fx.contains(.colorDrop), let drop = timing.drop {
            // Desaturated before the drop, snapping to full color over 150 ms on it.
            let sat = min(max((t - drop) / 0.15, 0), 1)
            if sat < 1 { img = img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: sat]) }
        }

        if fx.contains(.vignette) {
            img = img.applyingFilter("CIVignette", parameters: [
                kCIInputIntensityKey: 1.15 * amt,
                kCIInputRadiusKey: 1.8,
            ])
        }

        if fx.contains(.flash), pulse > 0.01 {
            // White overlay hit scaled by intensity so dark or saturated footage still flashes cleanly.
            let a = min(1.0, 0.85 * amt * pulse * pulse)
            img = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: a)).cropped(to: extent).composited(over: img)
        }

        // CapCut Black Flash: crisp solid-black cut on the beat, snapping back rapidly.
        if fx.contains(.blackFlash), live, i != nil, age < 0.18 {
            let hold = 0.035 + 0.03 * amt
            let fade = 0.075 + 0.03 * amt
            let a: Double
            if age < hold {
                a = 1.0
            } else {
                let p = min(1, (age - hold) / fade)
                a = max(0, 1 - p * p)
            }
            if a > 0.01 {
                img = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: a)).cropped(to: extent).composited(over: img)
            }
        }

        if fx.contains(.vhs) {
            // Grain moves every frame (offset by time), slight blur and lower saturation.
            let grainAmt = 0.07 * amt
            let grain = CIFilter(name: "CIRandomGenerator")!.outputImage!
                .transformed(by: CGAffineTransform(translationX: CGFloat((t * 997).truncatingRemainder(dividingBy: 512)),
                                                   y: CGFloat((t * 613).truncatingRemainder(dividingBy: 512))))
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: grainAmt, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: grainAmt, y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: grainAmt, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: -grainAmt / 2, y: -grainAmt / 2, z: -grainAmt / 2, w: 0),
                ])
                .cropped(to: extent)
            img = img
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.8])
                .clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: w / 1080 * 1.2 * CGFloat(amt)])
                .cropped(to: extent)
                .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: grain])
        }
        return img
    }
}
