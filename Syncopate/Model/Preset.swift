import Foundation

/// One-click looks: each sets existing edit values together (a reel clip's `ClipEdit`, or the Editor's `Project`).
struct Preset: Hashable, Sendable {
    var name: String
    /// Camera-mic blend: Club (the room blend from Settings) vs Studio (none).
    var club: Bool
    /// `ClipEdit.loudness` tag.
    var loudness: String
    /// Whole-clip FX; beat FX start at the drop.
    var fx: Set<FX>
    var captionStyle: CaptionStyle
    var captionPosition: CaptionPosition
    /// Editor canvas 16:9; reel clips are always 9:16.
    var landscape: Bool

    static let all = [
        Preset(name: "Studio session", club: false, loudness: "-14", fx: [.haloBlur],
               captionStyle: .rise, captionPosition: .lower, landscape: false),
        Preset(name: "DJ set moment", club: true, loudness: "-12", fx: [.zoom, .flash],
               captionStyle: .punch, captionPosition: .middle, landscape: false),
        Preset(name: "Track breakdown", club: false, loudness: "-14", fx: [.miniZoom],
               captionStyle: .marker, captionPosition: .lower, landscape: true),
        Preset(name: "Talking head", club: false, loudness: "-14", fx: [],
               captionStyle: .editorial, captionPosition: .lower, landscape: false),
    ]
}

/// Animated DJ/producer Track ID lower-third card shown inside the safe zone.
struct TrackIDCard: Codable, Hashable, Sendable {
    var enabled = false
    var artist = ""
    var title = ""
    var label = ""
    /// Optional clip-time start; nil defaults to `trimIn + 0.4` (or the drop when snapped).
    var startTime: Double?
    var duration: Double = 4.0

    var hasContent: Bool {
        enabled && (!artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                    !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    /// Pure function of time for preview/export parity: returns `(opacity, slideXFraction)` where `slideXFraction` runs 1 → 0 on enter.
    static func visibility(at t: Double, start: Double, duration: Double = 4.0) -> (opacity: Double, slide: Double) {
        let dur = max(0.8, duration)
        let elapsed = t - start
        guard elapsed >= 0, elapsed <= dur else { return (0, 1) }
        let enterDur = min(0.32, dur * 0.25)
        let exitDur = min(0.28, dur * 0.25)
        if elapsed < enterDur {
            let p = min(max(elapsed / enterDur, 0), 1)
            let eased = 1 - pow(1 - p, 4)
            return (eased, 1 - eased)
        }
        if elapsed > dur - exitDur {
            let p = min(max((dur - elapsed) / exitDur, 0), 1)
            return (p, 0)
        }
        return (1, 0)
    }
}

/// Subtle persistent brand handle watermark placed inside the 9:16 safe zone.
struct BrandWatermark: Codable, Hashable, Sendable {
    enum Corner: String, Codable, CaseIterable, Hashable, Sendable {
        case topLeft = "Top Left"
        case topRight = "Top Right"
        case bottomLeft = "Bottom Left"
        case bottomRight = "Bottom Right"
    }

    var enabled = false
    var handle = ""
    var corner: Corner = .topRight
    var opacity: Double = 0.72

    var hasContent: Bool {
        enabled && !handle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Shareable `.syncopatepreset` style pack capturing caption look, audio target, FX, Track ID template, and watermark.
struct StylePack: Codable, Hashable, Sendable {
    var version = 1
    var name: String
    var blend: Double
    var loudness: String
    var truePeak: Double
    var fx: Set<FX>
    var fxFromDrop: Bool
    var fxIntensity: Double
    var fxSpeed: Double
    var captionStyle: CaptionStyle
    var captionPosition: CaptionPosition
    var captionSize: Double
    var trackID: TrackIDCard
    var watermark: BrandWatermark

    static let fileExtension = "syncopatepreset"

    init(name: String, from edit: ClipEdit) {
        self.name = name
        self.blend = edit.blend
        self.loudness = edit.loudness
        self.truePeak = edit.truePeak
        self.fx = edit.fx
        self.fxFromDrop = edit.fxFromDrop
        self.fxIntensity = edit.fxIntensity
        self.fxSpeed = edit.fxSpeed
        self.captionStyle = edit.captionStyle
        self.captionPosition = edit.captionPosition
        self.captionSize = edit.captionSize
        self.trackID = edit.trackID
        self.watermark = edit.watermark
    }

    func encodeJSON() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(self)
    }

    static func decodeJSON(_ data: Data) throws -> StylePack {
        try JSONDecoder().decode(StylePack.self, from: data)
    }
}

extension Project {
    /// Editor has no beat grid or loudness target, so only captions and canvas apply.
    mutating func apply(_ p: Preset) {
        captionStyle = p.captionStyle
        captionPosition = p.captionPosition
        landscape = p.landscape
    }
}
