import CoreGraphics
import Foundation

/// One placed piece of media on the free-edit timeline. Sources are only read; everything here is a reference.
struct TrackClip: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var path: String
    /// 0 = V1 (bottom). Higher tracks draw on top.
    var track: Int
    /// Timeline seconds where the clip starts.
    var start: Double
    /// Source seconds the clip starts from.
    var sourceIn: Double
    var length: Double
    /// Full source length, the limit for trims.
    var sourceDuration: Double
    var hasVideo = true
    /// Displayed source width / height, for laying out the PiP before the composition is built.
    var aspect = 16.0 / 9.0
    var volume = 1.0
    /// Cover the whole canvas; off = picture-in-picture at `scale`/`x`/`y`.
    var fill = true
    /// PiP width as a fraction of the canvas width.
    var scale = 0.38
    /// PiP center, normalized, origin top-left.
    var x = 0.74, y = 0.78

    var end: Double { start + length }

    /// PiP center that tucks the frame into a corner (`cx`, `cy` are 0 or 1) with a 4% margin.
    func corner(_ cx: Double, _ cy: Double, canvas: CGSize) -> (x: Double, y: Double) {
        let halfW = scale / 2, halfH = scale * canvas.width / aspect / canvas.height / 2
        let mx = 0.04, my = 0.04 * canvas.width / canvas.height
        return (cx == 0 ? mx + halfW : 1 - mx - halfW, cy == 0 ? my + halfH : 1 - my - halfH)
    }
    var name: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }

    /// Where the source frame lands on the canvas (top-left origin). Fill covers and crops; PiP keeps the aspect.
    func rect(canvas: CGSize, source: CGSize) -> CGRect {
        guard source.width > 0, source.height > 0 else { return CGRect(origin: .zero, size: canvas) }
        if fill {
            let s = max(canvas.width / source.width, canvas.height / source.height)
            let w = source.width * s, h = source.height * s
            return CGRect(x: (canvas.width - w) / 2, y: (canvas.height - h) / 2, width: w, height: h)
        }
        let w = canvas.width * scale, h = w * source.height / source.width
        return CGRect(x: canvas.width * x - w / 2, y: canvas.height * y - h / 2, width: w, height: h)
    }
}

/// The free-edit timeline: any number of clips on stacked tracks, no auto-sync.
struct Project: Codable, Hashable, Sendable {
    var clips: [TrackClip] = []
    var tracks = 3
    var landscape = false
    /// Timeline-time captions, burned in on export.
    var captions: [CaptionLine] = []
    var captionStyle = CaptionStyle.rise
    var captionPosition = CaptionPosition.lower
    var captionSize = 1.0
    var fx: Set<FX> = []
    var fxIntensity = 0.75
    var fxSpeed = 1.0

    init() {}

    /// Field by field so a project saved before a field existed still opens.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? d }
        clips = v(.clips, clips); tracks = v(.tracks, tracks); landscape = v(.landscape, landscape)
        captions = v(.captions, captions); captionStyle = v(.captionStyle, captionStyle)
        captionPosition = v(.captionPosition, captionPosition); captionSize = v(.captionSize, captionSize)
        fx = v(.fx, fx); fxIntensity = v(.fxIntensity, fxIntensity); fxSpeed = v(.fxSpeed, fxSpeed)
    }

    var duration: Double { clips.map(\.end).max() ?? 0 }

    /// Captions placed by playback: a column as wide as a 9:16 frame of this height, so landscape keeps reel-sized text.
    var captionColumn: CGSize { CGSize(width: canvas.height * 9 / 16, height: canvas.height) }
    var canvas: CGSize { landscape ? CGSize(width: 1920, height: 1080) : CGSize(width: 1080, height: 1920) }

    /// True when `clip` sits on its track without overlapping another clip there.
    func fits(_ clip: TrackClip) -> Bool {
        clip.start >= 0 && clips.allSatisfy { $0.id == clip.id || $0.track != clip.track || $0.end <= clip.start + 1e-6 || $0.start >= clip.end - 1e-6 }
    }

    /// Places new media at `start`, on `track` or the first track above it with room (adding one if needed).
    mutating func insert(_ clip: TrackClip) {
        var c = clip
        c.start = max(0, c.start)
        while !fits(c) { c.track += 1 }
        tracks = max(tracks, c.track + 1)
        clips.append(c)
    }

    /// Cuts the clip at timeline time `t`; returns the new right-hand piece's id.
    @discardableResult
    mutating func split(_ id: TrackClip.ID, at t: Double) -> TrackClip.ID? {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return nil }
        let c = clips[i]
        guard t > c.start + 0.05, t < c.end - 0.05 else { return nil }
        var right = c
        right.id = UUID()
        right.start = t
        right.sourceIn = c.sourceIn + (t - c.start)
        right.length = c.end - t
        clips[i].length = t - c.start
        clips.append(right)
        return right.id
    }

    /// Edges the timeline snaps to: zero, the playhead and every other clip's in/out.
    func snapPoints(excluding id: TrackClip.ID?, playhead: Double) -> [Double] {
        [0, playhead] + clips.filter { $0.id != id }.flatMap { [$0.start, $0.end] }
    }
}
