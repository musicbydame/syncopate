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
    /// Disabled clips stay on the timeline (dimmed) without rendering video or audio.
    var enabled = true
    /// Playback speed multiplier (0.5…2.0). `length` is always timeline duration.
    var speed = 1.0
    /// Optional freeze-frame hold (repeats the frame at `sourceIn` for `length`).
    var freeze = false
    /// Audio/video fade durations in seconds.
    var fadeIn = 0.0
    var fadeOut = 0.0
    /// Optional timeline label color ("violet", "mint", "amber", "coral").
    var labelColor: String?

    init(id: UUID = UUID(), path: String, track: Int, start: Double, sourceIn: Double, length: Double,
         sourceDuration: Double, hasVideo: Bool = true, aspect: Double = 16.0 / 9.0, volume: Double = 1.0,
         fill: Bool = true, scale: Double = 0.38, x: Double = 0.74, y: Double = 0.78, enabled: Bool = true,
         speed: Double = 1.0, freeze: Bool = false, fadeIn: Double = 0.0, fadeOut: Double = 0.0, labelColor: String? = nil) {
        self.id = id; self.path = path; self.track = track; self.start = start; self.sourceIn = sourceIn
        self.length = length; self.sourceDuration = sourceDuration; self.hasVideo = hasVideo; self.aspect = aspect
        self.volume = volume; self.fill = fill; self.scale = scale; self.x = x; self.y = y
        self.enabled = enabled; self.speed = speed; self.freeze = freeze; self.fadeIn = fadeIn
        self.fadeOut = fadeOut; self.labelColor = labelColor
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? d }
        id = v(.id, UUID())
        path = try c.decode(String.self, forKey: .path)
        track = try c.decode(Int.self, forKey: .track)
        start = try c.decode(Double.self, forKey: .start)
        sourceIn = try c.decode(Double.self, forKey: .sourceIn)
        length = try c.decode(Double.self, forKey: .length)
        sourceDuration = try c.decode(Double.self, forKey: .sourceDuration)
        hasVideo = v(.hasVideo, true); aspect = v(.aspect, 16.0 / 9.0); volume = v(.volume, 1.0)
        fill = v(.fill, true); scale = v(.scale, 0.38); x = v(.x, 0.74); y = v(.y, 0.78)
        enabled = v(.enabled, true); speed = v(.speed, 1.0); freeze = v(.freeze, false)
        fadeIn = v(.fadeIn, 0.0); fadeOut = v(.fadeOut, 0.0); labelColor = v(.labelColor, nil)
    }

    static func roughCutShot(path: String, duration: Double) -> TrackClip {
        let length = min(3, duration)
        return TrackClip(path: path, track: 0, start: 0, sourceIn: (duration - length) / 2,
                         length: length, sourceDuration: duration)
    }

    var end: Double { start + length }
    /// Source media span consumed by this clip on the timeline (≥50 ms for freeze frames so 24 fps always has a frame).
    var sourceSpan: Double { freeze ? min(0.05, max(0.01, sourceDuration - sourceIn)) : length * max(0.1, speed) }

    /// PiP center that tucks the frame into a corner (`cx`, `cy` are 0 or 1) with a 4% margin.
    func corner(_ cx: Double, _ cy: Double, canvas: CGSize) -> (x: Double, y: Double) {
        let safeAspect = (aspect.isFinite && aspect > 0) ? aspect : (16.0 / 9.0)
        let safeH = max(canvas.height, 1)
        let halfW = scale / 2, halfH = scale * canvas.width / safeAspect / safeH / 2
        let mx = 0.04, my = 0.04 * canvas.width / safeH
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
    /// Timed FX spans on the Editor's FX lane.
    var fxClips: [FXClip] = []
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
        fx = v(.fx, fx); fxClips = v(.fxClips, fxClips); fxIntensity = v(.fxIntensity, fxIntensity); fxSpeed = v(.fxSpeed, fxSpeed)
    }

    var duration: Double { clips.map(\.end).max() ?? 0 }

    var canvas: CGSize { landscape ? CGSize(width: 1920, height: 1080) : CGSize(width: 1080, height: 1920) }

    /// True when `clip` sits on its track without overlapping another clip there.
    func fits(_ clip: TrackClip) -> Bool {
        clip.start >= 0 && clips.allSatisfy { $0.id == clip.id || $0.track != clip.track || $0.end <= clip.start + 1e-6 || $0.start >= clip.end - 1e-6 }
    }

    /// Imports a Sync clip into the timeline preserving trims, synced audio file offset, captions, and timed FX.
    @discardableResult
    mutating func importSynced(_ clip: Clip, duration: Double, aspect: Double, masterDuration: Double?) -> Set<TrackClip.ID> {
        let trimIn = max(0, min(clip.edit.trimIn, max(0, duration - 0.1)))
        let trimOut = min(clip.edit.trimOut ?? duration, duration)
        let length = max(0.1, trimOut - trimIn)
        let t0 = self.duration
        let safeAspect = (aspect.isFinite && aspect > 0) ? aspect : (9.0 / 16.0)

        var added: Set<TrackClip.ID> = []
        let hasMaster = clip.analysis?.masterPath != nil && (masterDuration ?? 0).isFinite && (masterDuration ?? 0) > 0
        let video = TrackClip(
            path: clip.url.path, track: 0, start: t0, sourceIn: trimIn, length: length,
            sourceDuration: duration, hasVideo: true, aspect: safeAspect,
            volume: hasMaster ? clip.edit.blend : 1.0, fill: true
        )
        insert(video)
        added.insert(video.id)

        if let masterPath = clip.analysis?.masterPath, let masterDur = masterDuration, masterDur.isFinite, masterDur > 0 {
            let audioOffset = (clip.analysis?.offset ?? 0) + clip.edit.nudge + trimIn
            let srcStart = max(0, audioOffset)
            let tlStart = t0 + max(0, -audioOffset)
            let audioLen = min(masterDur, audioOffset + length) - srcStart
            if audioLen > 0.05 {
                let audio = TrackClip(
                    path: masterPath, track: 1, start: tlStart, sourceIn: srcStart, length: audioLen,
                    sourceDuration: masterDur, hasVideo: false, aspect: safeAspect, volume: 1.0, fill: false
                )
                insert(audio)
                added.insert(audio.id)
            }
        }

        let shift = t0 - trimIn
        let hadNoCaptions = captions.isEmpty
        let shiftedCaptions: [CaptionLine] = clip.edit.captions.compactMap { line in
            let words = line.words.compactMap { w -> CaptionWord? in
                let s = max(trimIn, w.start), e = min(trimOut, w.end)
                guard e > s + 0.005 else { return nil }
                return CaptionWord(text: w.text, start: s + shift, end: e + shift)
            }
            return words.isEmpty ? nil : CaptionLine(words: words)
        }
        if !shiftedCaptions.isEmpty {
            captions = Captions.normalized(captions + shiftedCaptions)
            if hadNoCaptions {
                captionStyle = clip.edit.captionStyle
                captionPosition = clip.edit.captionPosition
                captionSize = clip.edit.captionSize
            }
        }

        let hadNoFX = fxClips.isEmpty && fx.isEmpty
        for item in clip.edit.fxClips {
            let s = max(trimIn, item.start), e = min(trimOut, item.end)
            guard e - s >= 0.1 else { continue }
            insertFX(FXClip(fx: item.fx, track: item.track, start: s + shift, end: e + shift,
                            intensity: item.intensity, speed: item.speed))
        }
        if hadNoFX {
            fx = clip.edit.fx
            fxIntensity = clip.edit.fxIntensity
            fxSpeed = clip.edit.fxSpeed
        }
        return added
    }

    /// Places new media at `start`, on `track` or the first track above it with room (adding one if needed).
    mutating func insert(_ clip: TrackClip) {
        var c = clip
        c.start = max(0, c.start)
        while !fits(c) { c.track += 1 }
        tracks = max(tracks, c.track + 1)
        clips.append(c)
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

    /// Shifts a mixed selection together by `dt` (clips also by `trackDelta`). Returns false and changes nothing
    /// when a moved clip would overlap an unselected one; FX bump to a free layer like any other FX edit.
    @discardableResult
    mutating func moveGroup(clips ids: Set<TrackClip.ID>, fx fxIDs: Set<FXClip.ID>, captions capIDs: Set<CaptionLine.ID>,
                            by dt: Double, trackDelta: Int) -> Bool {
        let moving = clips.filter { ids.contains($0.id) }
        let movingFX = fxClips.filter { fxIDs.contains($0.id) }
        let starts = moving.map(\.start) + movingFX.map(\.start) + captions.filter { capIDs.contains($0.id) }.map(\.start)
        guard let minStart = starts.min() else { return false }
        // Clamp uniformly so relative spacing and track offsets stay intact.
        let safeDT = max(dt, -minStart)
        let safeTrack = moving.isEmpty ? 0 : min(max(trackDelta, -(moving.map(\.track).min() ?? 0)), (tracks - 1) - (moving.map(\.track).max() ?? 0))
        var check = self
        check.clips = clips.filter { !ids.contains($0.id) }
        for var c in moving {
            c.start = max(0, c.start + safeDT)
            c.track += safeTrack
            guard check.fits(c) else { return false }
            check.clips.append(c)
        }
        clips = check.clips
        fxClips.removeAll { fxIDs.contains($0.id) }
        for f in movingFX.sorted(by: { $0.start < $1.start }) { insertFX(f.retimed(start: f.start + safeDT, end: f.end + safeDT)) }
        captions = Captions.normalized(captions.map { capIDs.contains($0.id) ? $0.retimed(start: $0.start + safeDT, end: $0.end + safeDT) : $0 })
        return true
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
        right.sourceIn = c.freeze ? c.sourceIn : c.sourceIn + (t - c.start) * max(0.1, c.speed)
        right.length = c.end - t
        right.fadeIn = 0
        clips[i].length = t - c.start
        clips[i].fadeOut = 0
        clips.append(right)
        return right.id
    }

    /// Edges the timeline snaps to: zero, the playhead and every other clip's in/out.
    func snapPoints(excluding id: TrackClip.ID?, playhead: Double) -> [Double] {
        [0, playhead] + clips.filter { $0.id != id }.flatMap { [$0.start, $0.end] }
    }

    /// Source files that aren't on disk.
    func missingPaths(exists: (String) -> Bool = FileManager.default.fileExists(atPath:)) -> Set<String> {
        Set(clips.map(\.path).filter { !exists($0) })
    }

    /// Points clips at `old` to `new`, then every other missing clip to a same-named file beside `new` when one exists.
    mutating func relink(_ old: String, to new: String, exists: (String) -> Bool = FileManager.default.fileExists(atPath:)) {
        let folder = URL(fileURLWithPath: new).deletingLastPathComponent()
        for i in clips.indices {
            if clips[i].path == old {
                clips[i].path = new
            } else if !exists(clips[i].path) {
                let candidate = folder.appendingPathComponent(URL(fileURLWithPath: clips[i].path).lastPathComponent).path
                if exists(candidate) { clips[i].path = candidate }
            }
        }
    }

    static let fileExtension = "syncopate"

    /// `<name>.syncopate` in `folder`, numbered ("Untitled 2") when taken.
    static func freeURL(_ name: String, in folder: URL, exists: (String) -> Bool = FileManager.default.fileExists(atPath:)) -> URL {
        var n = 1, url = folder.appendingPathComponent(name).appendingPathExtension(fileExtension)
        while exists(url.path) {
            n += 1
            url = folder.appendingPathComponent("\(name) \(n)").appendingPathExtension(fileExtension)
        }
        return url
    }

    /// Moves the old single-project autosave into `folder` as "Untitled" when no named project exists yet; returns its new URL.
    static func migrateLegacy(_ legacy: URL, into folder: URL) -> URL? {
        let fm = FileManager.default
        let existing = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        guard fm.fileExists(atPath: legacy.path), !existing.contains(where: { $0.pathExtension == fileExtension }) else { return nil }
        let dest = folder.appendingPathComponent("Untitled").appendingPathExtension(fileExtension)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.moveItem(at: legacy, to: dest)
            return dest
        } catch {
            return nil
        }
    }
}

extension Project {
    enum CaptionInput: Hashable, Sendable {
        case mix, camera, music, track(Int)

        var title: String {
            switch self {
            case .mix: "All tracks"
            case .camera: "Camera audio"
            case .music: "Music files"
            case .track(let t): "V\(t + 1) only"
            }
        }
    }

    /// Isolated inputs use the original recording, even when muted under the music.
    func captionAudio(_ input: CaptionInput) -> Project {
        var copy = self
        copy.clips = clips.filter { clip in
            guard clip.enabled, !clip.freeze else { return false }
            switch input {
            case .mix: return true
            case .camera: return clip.hasVideo
            case .music: return !clip.hasVideo
            case .track(let t): return clip.track == t
            }
        }
        if input == .camera || input == .music {
            for i in copy.clips.indices {
                copy.clips[i].volume = 1
                copy.clips[i].fadeIn = 0
                copy.clips[i].fadeOut = 0
            }
        }
        return copy
    }
}
