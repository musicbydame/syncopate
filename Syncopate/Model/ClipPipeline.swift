import AVFoundation
import AppKit
import CryptoKit

/// Ingest stages after indexing. Everything it writes goes to the cache folder; sources are only read.
enum ClipPipeline {
    struct State: Codable { var analysis: ClipAnalysis; var edit: ClipEdit }

    /// Per-clip cache folder keyed by path + mtime, so an edited re-drop starts fresh.
    static func cacheURL(for url: URL, _ name: String) throws -> URL {
        let root = URL(fileURLWithPath: UserDefaults.standard.string(forKey: Prefs.proxyCache) ?? Prefs.defaultProxyCache)
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?
            .timeIntervalSince1970 ?? 0
        let key = SHA256.hash(data: Data("\(url.path)|\(mtime)".utf8)).map { String(format: "%02x", $0) }.joined()
        let dir = root.appendingPathComponent(key, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    static func load(_ url: URL) -> State? {
        guard let file = try? cacheURL(for: url, "analysis.json"), let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(State.self, from: data)
    }

    static func save(_ state: State, for url: URL) {
        guard let file = try? cacheURL(for: url, "analysis.json"), let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: file, options: .atomic)
    }

    /// Stage 2 (sync) → `onSynced`, then stage 3 (beats, drop, loudness). `master` forces a manual link.
    static func run(_ url: URL, duration: Double, master manual: URL? = nil,
                    onSynced: @MainActor @Sendable (ClipAnalysis) -> Void) async -> ClipAnalysis {
        var a = ClipAnalysis()
        a.filmstrip = await filmstrip(url, duration: duration)
        let scratch8k = (try? await AudioSyncEngine.readMono(url, sampleRate: AudioSyncEngine.coarseRate)) ?? []
        let hasReference = scratch8k.contains { abs($0) > 1e-5 }
        guard hasReference || manual != nil else { return a }
        let rate = AudioSyncEngine.coarseRate
        let n8 = Int(duration * rate)

        let defaults = UserDefaults.standard
        let threshold = defaults.object(forKey: Prefs.syncConfidence) as? Double ?? Prefs.defaultSyncConfidence
        let autoSync = hasReference && (defaults.object(forKey: Prefs.autoSync) as? Bool ?? true)
        var match: (master: URL, lag: Int, confidence: Double, master8k: [Float])?
        if let manual, let m8 = try? await AudioSyncEngine.readMono(manual, sampleRate: rate), !m8.isEmpty {
            // Free edit: master starts at 0 and the user slides it on the timeline.
            let lag = autoSync ? AudioSyncEngine.coarseLag(master: m8, scratch: scratch8k) : 0
            match = (manual, lag, autoSync ? AudioSyncEngine.ncc(master: m8, scratch: scratch8k, lag: lag) : 0, m8)
        } else if manual == nil, autoSync, defaults.object(forKey: Prefs.autoProcess) as? Bool ?? true {
            let folder = URL(fileURLWithPath: defaults.string(forKey: Prefs.mastersFolder) ?? Prefs.defaultMastersFolder)
            let names = AudioSyncEngine.candidates(in: folder, near: url.deletingPathExtension().lastPathComponent)
            match = await AudioSyncEngine.autoMatch(scratch8k: scratch8k, candidates: names, threshold: threshold)
        }

        var source8k = scratch8k
        if let match {
            let coarse = Double(match.lag) / rate
            let fine = autoSync ? try? await AudioSyncEngine.refine(scratch: url, master: match.master, coarse: coarse) : nil
            a.masterPath = match.master.path
            a.coarseOffset = coarse
            a.offset = fine?.offset ?? coarse
            a.confidence = match.confidence
            a.transientCamera = fine?.transientCamera ?? []
            a.transientMaster = fine?.transientMaster ?? []
            source8k = AudioSyncEngine.segment(match.master8k, start: Int((a.offset * rate).rounded()), count: n8)
            // Whole master at 100 buckets/s, so the lane can redraw any offset while it is dragged.
            a.peaks = AudioSyncEngine.peaks(match.master8k, size: 80)
            a.peaksRate = rate / 80
        } else {
            a.peaks = AudioSyncEngine.peaks(AudioSyncEngine.segment(source8k, start: 0, count: n8), buckets: 1200)
        }

        // Camera mic, 250 Hz high-passed for the Club blend (room bass would phase against the master's sub).
        if hasReference, let cam = try? await AudioSyncEngine.readMono(url, sampleRate: AudioSyncEngine.fineRate),
           let out = try? cacheURL(for: url, "camera-hpf.caf"),
           (try? AudioSyncEngine.writeMonoCAF(AudioSyncEngine.highPass(cam), to: out)) != nil {
            a.cameraFiltered = out.path
        }
        await onSynced(a)
        return await measure(a, source8k: source8k, duration: duration)
    }

    /// Stage 3 on the window the clip plays (master from `a.offset`, else camera audio): beats, drop, loudness.
    static func measure(_ a: ClipAnalysis, source8k: [Float], duration: Double) async -> ClipAnalysis {
        var a = a
        a.grid = BeatGridAnalyzer.analyze(source8k, sampleRate: AudioSyncEngine.coarseRate)
        if let path = a.masterPath, a.offset + duration > 0 {
            let fine = AudioSyncEngine.fineRate
            if let m48 = try? await AudioSyncEngine.readMono(URL(fileURLWithPath: path), sampleRate: fine, upTo: a.offset + duration) {
                let seg = AudioSyncEngine.segment(m48, start: Int(a.offset * fine), count: Int(duration * fine))
                (a.lufs, a.truePeak) = AudioSyncEngine.loudness(seg)
            }
        }
        return a
    }

    /// Free edit moved the master: re-run stage 3 on the new window.
    static func remeasure(_ a: ClipAnalysis, duration: Double) async -> ClipAnalysis {
        let rate = AudioSyncEngine.coarseRate
        guard let path = a.masterPath, a.offset + duration > 0,
              let m8 = try? await AudioSyncEngine.readMono(URL(fileURLWithPath: path), sampleRate: rate, upTo: a.offset + duration)
        else { return a }
        let source8k = AudioSyncEngine.segment(m8, start: Int((a.offset * rate).rounded()), count: Int(duration * rate))
        return await measure(a, source8k: source8k, duration: duration)
    }

    /// Fast-scrub proxy: 16 small frames across the clip for the timeline filmstrip.
    static func filmstrip(_ url: URL, duration: Double, count: Int = 16) async -> [String] {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 200, height: 200)
        var paths: [String] = []
        for i in 0..<count {
            guard let out = try? cacheURL(for: url, "strip-\(i).jpg") else { break }
            if !FileManager.default.fileExists(atPath: out.path) {
                let t = CMTime(seconds: duration * (Double(i) + 0.5) / Double(count), preferredTimescale: 600)
                guard let (cg, _) = try? await gen.image(at: t),
                      let jpg = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.75]),
                      (try? jpg.write(to: out)) != nil else { break }
            }
            paths.append(out.path)
        }
        return paths
    }
}
