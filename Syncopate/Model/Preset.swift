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

extension Project {
    /// Editor has no beat grid or loudness target, so only captions and canvas apply.
    mutating func apply(_ p: Preset) {
        captionStyle = p.captionStyle
        captionPosition = p.captionPosition
        landscape = p.landscape
    }
}
