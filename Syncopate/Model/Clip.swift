import Foundation

struct Clip: Identifiable, Hashable {
    enum Status: String {
        case processing = "Processing", synced = "Synced", ready = "Ready", exported = "Exported"
    }

    let url: URL
    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
    var duration: Double?
    var size: CGSize?
    var fps: Double?
    var thumb: URL?
    var status: Status = .processing
    var analysis: ClipAnalysis?
    var edit = ClipEdit()

    var trimOut: Double { min(edit.trimOut ?? .infinity, duration ?? 0) }
    var isLinked: Bool { analysis?.masterPath != nil }

    /// `9:16 | 4K | 30 fps` style meta line.
    var meta: String {
        guard let size else { return "—" }
        let aspect = size.height > size.width ? "9:16" : size.width > size.height ? "16:9" : "1:1"
        let long = max(size.width, size.height)
        let res = long >= 3840 ? "4K" : long >= 2560 ? "2.7K" : long >= 1920 ? "HD" : "\(Int(min(size.width, size.height)))p"
        return [aspect, res, fps.map { "\(Int($0.rounded())) fps" }].compactMap { $0 }.joined(separator: "  |  ")
    }
}

/// Results of the ingest pipeline; cached as JSON per clip so reopening is instant.
struct ClipAnalysis: Codable, Sendable, Hashable {
    var masterPath: String?
    var offset = 0.0, confidence = 0.0
    var grid: BeatGrid?
    var peaks: [Float] = []
    /// Set when `peaks` cover the whole master (buckets/s from master time 0); nil = peaks span the clip only.
    var peaksRate: Double?
    var lufs: Double?
    var truePeak: Double?
    var cameraFiltered: String?
    var filmstrip: [String] = []
    var transientCamera: [Float] = []
    var transientMaster: [Float] = []
}

/// User decisions on top of the analysis. Never touches source files.
struct ClipEdit: Codable, Sendable, Hashable {
    var nudge = 0.0
    var trimIn = 0.0
    var trimOut: Double?
    var blend = UserDefaults.standard.object(forKey: Prefs.studioBlend) as? Double ?? 0
    var loudness = UserDefaults.standard.string(forKey: Prefs.targetLUFS) ?? "-14"
    var truePeak = UserDefaults.standard.object(forKey: Prefs.truePeak) as? Double ?? -1.0
    var captions: [CaptionLine] = []
    var captionStyle = CaptionStyle(rawValue: UserDefaults.standard.string(forKey: Prefs.captionPreset) ?? "") ?? .rise
    var captionPosition = CaptionPosition.lower
    var captionSize = 1.0
    /// Optional acapella/vocal stem, aligned like the master; transcribed instead of the full mix.
    var vocalPath: String?
    enum CaptionSource: String, Codable, Sendable { case automatic, camera, music, stem }
    var captionSource = CaptionSource.automatic
    var fx: Set<FX> = []
    /// Timed FX spans placed on the clip's FX lane (CapCut / TikTok style).
    var fxClips: [FXClip] = []
    /// Beat FX only kick in at the drop (when one is detected), so the intro stays clean.
    var fxFromDrop = true
    var fxIntensity = 0.75
    var fxSpeed = 1.0
    /// Opening 0–3 s on-screen hook text (empty = off) and optional Trial Reel A/B hook variants.
    var hookTitle = ""
    var hookVariants: [String] = []
    /// On-device Vision subject tracking for 16:9 → 9:16 reframing.
    var smartReframe = false
    var reframeKeyframes: [ReframeKeyframe] = []
    /// Animated Track ID lower-third card and subtle corner brand watermark.
    var trackID = TrackIDCard()
    var watermark = BrandWatermark()

    init() {}

    /// Field by field so caches written before a field existed still load (and keep their edits).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? d }
        nudge = v(.nudge, nudge); trimIn = v(.trimIn, trimIn); trimOut = v(.trimOut, trimOut)
        blend = v(.blend, blend); loudness = v(.loudness, loudness); truePeak = v(.truePeak, truePeak)
        captions = v(.captions, captions); captionStyle = v(.captionStyle, captionStyle)
        captionPosition = v(.captionPosition, captionPosition); captionSize = v(.captionSize, captionSize)
        captionSource = v(.captionSource, .automatic)
        vocalPath = v(.vocalPath, vocalPath)
        fx = v(.fx, fx); fxClips = v(.fxClips, fxClips); fxFromDrop = v(.fxFromDrop, fxFromDrop)
        fxIntensity = v(.fxIntensity, fxIntensity); fxSpeed = v(.fxSpeed, fxSpeed)
        hookTitle = v(.hookTitle, hookTitle); hookVariants = v(.hookVariants, hookVariants)
        smartReframe = v(.smartReframe, smartReframe); reframeKeyframes = v(.reframeKeyframes, reframeKeyframes)
        trackID = v(.trackID, trackID); watermark = v(.watermark, watermark)
    }

    /// Same values the Audio tab's Studio / Club segment sets.
    mutating func apply(_ p: Preset) {
        let studio = UserDefaults.standard.object(forKey: Prefs.studioBlend) as? Double ?? 0
        blend = p.club ? UserDefaults.standard.object(forKey: Prefs.clubBlend) as? Double ?? 0.15 : studio
        loudness = p.loudness
        fx = p.fx
        captionStyle = p.captionStyle
        captionPosition = p.captionPosition
    }

    /// Applies a `.syncopatepreset` StylePack while keeping clip-specific trims, sync nudge, captions text, and reframe.
    mutating func apply(_ pack: StylePack) {
        func clamp(_ v: Double, _ lo: Double, _ hi: Double, fallback: Double) -> Double {
            v.isFinite ? min(hi, max(lo, v)) : fallback
        }
        blend = clamp(pack.blend, 0, 1, fallback: 0)
        loudness = ["-14", "-12", "raw"].contains(pack.loudness) ? pack.loudness : "-14"
        truePeak = clamp(pack.truePeak, -3.0, -0.1, fallback: -1.0)
        fx = pack.fx
        fxFromDrop = pack.fxFromDrop
        fxIntensity = clamp(pack.fxIntensity, 0, 1, fallback: 0.75)
        fxSpeed = clamp(pack.fxSpeed, 0.25, 4.0, fallback: 1.0)
        captionStyle = pack.captionStyle
        captionPosition = pack.captionPosition
        captionSize = clamp(pack.captionSize, 0.7, 1.3, fallback: 1.0)
        var tid = pack.trackID
        tid.startTime = nil  // auto-align Track ID timing to the target clip rather than stale source timestamps
        tid.duration = clamp(tid.duration, 0.8, 12.0, fallback: 4.0)
        trackID = tid
        var wm = pack.watermark
        wm.opacity = clamp(wm.opacity, 0.2, 1.0, fallback: 0.72)
        watermark = wm
    }

    var fxTrackCount: Int { FXClip.trackCount(in: fxClips) }

    /// Places an FX clip on its requested FX layer or bumps up to the first free FX layer so overlapping FX never stack.
    @discardableResult
    mutating func insertFX(_ clip: FXClip) -> FXClip {
        let placed = FXClip.placed(clip, in: fxClips)
        fxClips.append(placed)
        return placed
    }

    /// Updates an existing FX clip, bumping it to a free FX layer if the new span overlaps another FX on the same layer.
    mutating func updateFX(_ updated: FXClip) {
        guard let i = fxClips.firstIndex(where: { $0.id == updated.id }) else { return }
        fxClips[i] = FXClip.placed(updated, in: fxClips)
    }
}

enum Timecode {
    /// `0:08` — grid duration badges.
    static func short(_ seconds: Double?) -> String {
        guard let s = seconds, s.isFinite else { return "—" }
        let t = Int(s.rounded())
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    /// `00:00:24:12` — SMPTE-style hh:mm:ss:ff for the transport and inspector.
    static func smpte(_ seconds: Double?, fps: Double? = nil) -> String {
        guard let s = seconds, s.isFinite, s >= 0 else { return "--:--:--:--" }
        let rate = max(1, Int((fps ?? 30).rounded()))
        let frames = Int((s * Double(rate)).rounded(.down))
        let secs = frames / rate
        return String(format: "%02d:%02d:%02d:%02d", secs / 3600, (secs / 60) % 60, secs % 60, frames % rate)
    }
}
