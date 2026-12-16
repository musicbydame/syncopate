import AVFoundation
import Foundation

/// A camera angle aligned to a shared audio file's timeline.
struct MulticamAngle: Sendable, Hashable {
    var url: URL
    var duration: Double
    var aspect: Double
    /// Master time (s) that aligns with video t = 0.
    var offset: Double
    var confidence: Double
}

enum MulticamPacing: String, CaseIterable, Sendable {
    case fourBars = "4 bars"
    case twoBars = "2 bars"
    case oneBar = "1 bar"

    var beatsPerCut: Int {
        switch self {
        case .fourBars: 16
        case .twoBars: 8
        case .oneBar: 4
        }
    }

    var dropBeatsPerCut: Int {
        switch self {
        case .fourBars: 4
        case .twoBars: 4
        case .oneBar: 2
        }
    }
}

/// Aligns 2–4 camera angles to one audio file via `AudioSyncEngine` and generates beat-synced cuts for Editor.
enum MulticamSync {
    static let angleColors = ["violet", "coral", "amber", "mint"]

    /// Aligns every video in `videos` against `master` (decoding the master at 8 kHz once) and computes a beat grid.
    static func align(videos: [URL], master: URL, progress: (@Sendable (Double) -> Void)? = nil) async throws
        -> (angles: [MulticamAngle], grid: BeatGrid?, masterDuration: Double) {
        guard videos.count >= 2 else {
            throw NSError(domain: "Syncopate", code: 10, userInfo: [NSLocalizedDescriptionKey: "Select at least 2 video angles for Multicam Sync."])
        }
        let masterAsset = AVURLAsset(url: master)
        let masterDur = try await masterAsset.load(.duration).seconds
        guard masterDur.isFinite, masterDur > 0 else { throw SyncError.noAudio }
        let master8k = try await AudioSyncEngine.readMono(master, sampleRate: AudioSyncEngine.coarseRate)
        guard !master8k.isEmpty else { throw SyncError.noAudio }

        var angles: [MulticamAngle] = []
        let total = Double(videos.count + 1)
        for (i, url) in videos.enumerated() {
            try Task.checkCancellation()
            let asset = AVURLAsset(url: url)
            let (durCM, tracks) = try await asset.load(.duration, .tracks)
            let dur = durCM.seconds
            guard dur.isFinite, dur > 0 else { continue }
            var aspect = 9.0 / 16.0
            if let v = tracks.first(where: { $0.mediaType == .video }),
               let (natural, pt) = try? await v.load(.naturalSize, .preferredTransform) {
                let box = CGRect(origin: .zero, size: natural).applying(pt)
                if box.width > 0, box.height > 0 { aspect = box.width / box.height }
            }
            let sync = try await AudioSyncEngine.sync(scratch: url, master: master, master8k: master8k)
            angles.append(MulticamAngle(url: url, duration: dur, aspect: aspect, offset: sync.offset, confidence: sync.confidence))
            progress?(Double(i + 1) / total)
        }
        guard angles.count >= 2 else { throw SyncError.noOverlap }

        let minMaster = max(0, angles.map(\.offset).min() ?? 0)
        let maxMaster = min(masterDur, angles.map { $0.offset + $0.duration }.max() ?? masterDur)
        let span = max(0, maxMaster - minMaster)
        var grid: BeatGrid?
        if span >= 4 {
            let rate = AudioSyncEngine.coarseRate
            let seg = AudioSyncEngine.segment(master8k, start: Int((minMaster * rate).rounded()), count: Int((span * rate).rounded()))
            if let rawGrid = BeatGridAnalyzer.analyze(seg, sampleRate: rate) {
                // Shift beat and drop times back into master-clock coordinates.
                grid = BeatGrid(
                    bpm: rawGrid.bpm,
                    beats: rawGrid.beats.map { $0 + minMaster },
                    drop: rawGrid.drop.map { $0 + minMaster }
                )
            }
        }
        progress?(1.0)
        return (angles, grid, masterDur)
    }

    /// Pure beat-cut sequence builder: places angle cuts on V1 and the synced clean master on track 1.
    static func buildBeatCutProject(angles: [MulticamAngle], master: URL, masterDuration: Double,
                                    grid: BeatGrid?, pacing: MulticamPacing = .twoBars,
                                    doubleOnDrop: Bool = true) -> (project: Project, timelineOrigin: Double) {
        var project = Project()
        project.landscape = false
        guard !angles.isEmpty else { return (project, 0) }

        let origin = angles.map(\.offset).min() ?? 0
        let endMaster = angles.map { $0.offset + $0.duration }.max() ?? origin
        guard endMaster > origin + 0.1 else { return (project, origin) }

        // Place clean master audio on track 1 aligned with timeline t = 0 → master t = origin.
        let srcStart = max(0, origin)
        let tlStart = max(0, -origin)
        let audioLen = min(masterDuration, endMaster) - srcStart
        if audioLen > 0.05 {
            project.insert(TrackClip(
                path: master.path, track: 1, start: tlStart, sourceIn: srcStart, length: audioLen,
                sourceDuration: masterDuration, hasVideo: false, volume: 1.0, fill: false
            ))
        }

        // Build master-time cut boundaries snapped to beats.
        let beats: [Double] = {
            if let g = grid, !g.beats.isEmpty {
                return g.beats.filter { $0 > origin + 0.15 && $0 < endMaster - 0.15 }
            }
            // Fallback 128 BPM grid when audio has no detectable beats.
            let step = 60.0 / 128.0
            var synthetic: [Double] = []
            var t = origin + step
            while t < endMaster - 0.15 { synthetic.append(t); t += step }
            return synthetic
        }()

        var cuts: [Double] = [origin]
        let drop = doubleOnDrop ? grid?.drop : nil
        var idx = 0
        while idx < beats.count {
            let t = beats[idx]
            let inDrop = drop.map { t >= $0 - 0.05 } ?? false
            let strideBeats = inDrop ? pacing.dropBeatsPerCut : pacing.beatsPerCut
            let nextIdx = idx + max(1, strideBeats)
            if nextIdx < beats.count {
                let cutT = beats[nextIdx]
                if cutT - (cuts.last ?? origin) >= 0.4 { cuts.append(cutT) }
            }
            idx = nextIdx
        }
        if endMaster - (cuts.last ?? origin) >= 0.1 { cuts.append(endMaster) }

        // Assign each beat segment to an available angle, preferring full-span coverage and alternating cameras.
        var lastAngleIdx = -1
        for (a, b) in zip(cuts, cuts.dropFirst()) where b - a >= 0.1 {
            let mid = (a + b) / 2
            let fullCoverage = angles.indices.filter { i in
                let ang = angles[i]
                return ang.offset <= a + 0.01 && b <= ang.offset + ang.duration + 0.01
            }
            let available = !fullCoverage.isEmpty ? fullCoverage : angles.indices.filter { i in
                let ang = angles[i]
                return ang.offset <= mid && mid < ang.offset + ang.duration
            }
            guard !available.isEmpty else { continue }
            let pickedIdx: Int = {
                if let next = available.first(where: { $0 > lastAngleIdx }) { return next }
                if let other = available.first(where: { $0 != lastAngleIdx }) { return other }
                return available[0]
            }()
            lastAngleIdx = pickedIdx
            let ang = angles[pickedIdx]
            let segStart = max(a, ang.offset)
            let segEnd = min(b, ang.offset + ang.duration)
            let len = segEnd - segStart
            guard len >= 0.1 else { continue }
            var clip = TrackClip(
                path: ang.url.path, track: 0, start: segStart - origin,
                sourceIn: segStart - ang.offset, length: len,
                sourceDuration: ang.duration, hasVideo: true, aspect: ang.aspect,
                volume: 0, fill: true
            )
            clip.labelColor = angleColors[pickedIdx % angleColors.count]
            project.insert(clip)
        }
        return (project, origin)
    }
}
