import AVFoundation
import Accelerate

enum SyncError: Error { case noAudio, noOverlap }

struct SyncResult: Sendable, Equatable {
    /// Master time (s) that lines up with video t = 0. Negative = video starts before the master.
    var offset: Double
    /// Normalized cross-correlation at the match, 0…1.
    var confidence: Double
    /// ±50 ms at 48 kHz around the strongest camera transient, aligned at `offset`.
    var transientCamera: [Float] = []
    var transientMaster: [Float] = []
}

/// Camera-scratch ↔ master alignment. Pure functions over files/arrays: no app state, so the test bundle compiles it directly.
enum AudioSyncEngine {
    static let coarseRate = 8000.0
    static let fineRate = 48000.0
    static let audioExtensions: Set<String> = ["wav", "aif", "aiff", "m4a", "mp3", "caf", "flac"]
    private static let uncompressedPCM: Set<String> = ["wav", "aif", "aiff", "caf"]

    // MARK: PCM

    /// Mono Float32 at `sampleRate` from the first audio track; AVAssetReader does the resample (e.g. 44.1 → 48 kHz).
    /// Seeks directly on uncompressed PCM; decodes from zero on compressed formats for sample-accurate priming.
    static func readMono(_ url: URL, sampleRate: Double, from start: Double = 0, upTo end: Double? = nil) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw SyncError.noAudio }
        let reader = try AVAssetReader(asset: asset)
        let seekStart = uncompressedPCM.contains(url.pathExtension.lowercased()) && start > 0.1 ? max(0, start - 0.05) : 0
        if let end {
            guard end > -0.05 else { return [] }
            let t0 = CMTime(seconds: seekStart, preferredTimescale: 48000)
            let t1 = CMTime(seconds: max(seekStart, end + 0.05), preferredTimescale: 48000)
            reader.timeRange = CMTimeRange(start: t0, end: t1)
        } else if seekStart > 0 {
            reader.timeRange = CMTimeRange(start: CMTime(seconds: seekStart, preferredTimescale: 48000), duration: .positiveInfinity)
        }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        out.alwaysCopiesSampleData = false
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? SyncError.noAudio }
        var samples: [Float] = []
        let first = Int((start * sampleRate).rounded())
        let limit = end.map { Int(($0 * sampleRate).rounded()) } ?? Int.max
        while let buf = out.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = buf.dataBuffer else { continue }
            let timestamp = buf.presentationTimeStamp.seconds
            guard timestamp.isFinite else { throw SyncError.noAudio }
            let at = Int((timestamp * sampleRate).rounded())
            let lo = max(first, at)
            let hi = min(limit, at + CMBlockBufferGetDataLength(block) / 4)
            guard hi > lo else { continue }
            if hi - first > samples.count {
                samples.append(contentsOf: repeatElement(0, count: hi - first - samples.count))
            }
            let result = samples.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: (lo - at) * 4, dataLength: (hi - lo) * 4,
                                           destination: raw.baseAddress! + (lo - first) * 4)
            }
            guard result == kCMBlockBufferNoErr else { throw SyncError.noAudio }
        }
        if reader.status == .failed { throw reader.error ?? SyncError.noAudio }
        return samples
    }

    /// Per-channel Float32 PCM (1 channel for mono, 2 for stereo/multichannel) without stereo→mono summing.
    static func readChannels(_ url: URL, sampleRate: Double, from start: Double = 0, upTo end: Double? = nil) async throws -> [[Float]] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw SyncError.noAudio }
        let descs = try await track.load(.formatDescriptions)
        let srcChannels = descs.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame }.map(Int.init) ?? 2
        let chCount = srcChannels == 1 ? 1 : 2
        let reader = try AVAssetReader(asset: asset)
        let seekStart = uncompressedPCM.contains(url.pathExtension.lowercased()) && start > 0.1 ? max(0, start - 0.05) : 0
        if let end {
            guard end > -0.05 else { return Array(repeating: [], count: chCount) }
            let t0 = CMTime(seconds: seekStart, preferredTimescale: 48000)
            let t1 = CMTime(seconds: max(seekStart, end + 0.05), preferredTimescale: 48000)
            reader.timeRange = CMTimeRange(start: t0, end: t1)
        } else if seekStart > 0 {
            reader.timeRange = CMTimeRange(start: CMTime(seconds: seekStart, preferredTimescale: 48000), duration: .positiveInfinity)
        }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: chCount,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        out.alwaysCopiesSampleData = false
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? SyncError.noAudio }
        let first = Int((start * sampleRate).rounded())
        let limit = end.map { Int(($0 * sampleRate).rounded()) } ?? Int.max
        var channels = Array(repeating: [Float](), count: chCount)
        var scratch: [Float] = []
        while let buf = out.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = buf.dataBuffer else { continue }
            let timestamp = buf.presentationTimeStamp.seconds
            guard timestamp.isFinite else { throw SyncError.noAudio }
            let byteLen = CMBlockBufferGetDataLength(block)
            let frameCount = byteLen / (4 * chCount)
            guard frameCount > 0 else { continue }
            let at = Int((timestamp * sampleRate).rounded())
            let lo = max(first, at)
            let hi = min(limit, at + frameCount)
            guard hi > lo else { continue }
            let neededFrames = hi - first
            for c in 0..<chCount where neededFrames > channels[c].count {
                channels[c].append(contentsOf: repeatElement(0, count: neededFrames - channels[c].count))
            }
            let copyFrames = hi - lo
            let copyFloats = copyFrames * chCount
            if scratch.count < copyFloats { scratch = [Float](repeating: 0, count: copyFloats) }
            let res = scratch.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: (lo - at) * 4 * chCount, dataLength: copyFloats * 4, destination: raw.baseAddress!)
            }
            guard res == kCMBlockBufferNoErr else { throw SyncError.noAudio }
            let dstStart = lo - first
            if chCount == 1 {
                channels[0].replaceSubrange(dstStart..<(dstStart + copyFrames), with: scratch[0..<copyFrames])
            } else {
                for f in 0..<copyFrames {
                    channels[0][dstStart + f] = scratch[f * 2]
                    channels[1][dstStart + f] = scratch[f * 2 + 1]
                }
            }
        }
        if reader.status == .failed { throw reader.error ?? SyncError.noAudio }
        return channels
    }

    static func writeMonoCAF(_ x: [Float], to url: URL, sampleRate: Double = fineRate) throws {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: fmt.settings)
        guard !x.isEmpty else { return }
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(x.count))!
        buf.frameLength = AVAudioFrameCount(x.count)
        x.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
        try file.write(from: buf)
    }

    // MARK: Correlation

    /// GCC-PHAT-β lag in samples: master[lag + n] ≈ scratch[n]. Whitening keeps the peak sharp through room coloration.
    /// Uses chunked overlap-add on long masters (e.g. 1–2 hr DJ sets) so peak FFT memory stays bounded.
    static func coarseLag(master m: [Float], scratch s: [Float], beta: Float = 0.7) -> Int {
        guard !m.isEmpty, !s.isEmpty else { return 0 }
        let maxSingleFFT = 1 << 20  // ~131 s at 8 kHz
        if m.count + s.count <= maxSingleFFT || m.count <= s.count * 2 {
            return coarseLagSingle(master: m, scratch: s, beta: beta).lag
        }
        let chunkLen = max(s.count * 2, 1 << 19)
        let step = max(1, chunkLen - s.count)
        var bestNCC = -Double.infinity
        var bestNormPeak = -Float.infinity
        var bestLag = 0
        var offset = 0
        while offset < m.count {
            let end = min(m.count, offset + chunkLen)
            let slice = Array(m[offset..<end])
            let (lag, normPeak) = coarseLagSingle(master: slice, scratch: s, beta: beta)
            let globalLag = offset + lag
            let score = ncc(master: m, scratch: s, lag: globalLag)
            if score > bestNCC || (score == bestNCC && normPeak > bestNormPeak) {
                bestNCC = score
                bestNormPeak = normPeak
                bestLag = globalLag
            }
            if end == m.count { break }
            offset += step
        }
        return bestLag
    }

    private static func coarseLagSingle(master m: [Float], scratch s: [Float], beta: Float) -> (lag: Int, score: Float) {
        var n = 8
        while n < m.count + s.count { n <<= 1 }
        guard let fwd = try? vDSP.DiscreteFourierTransform<Float>(count: n, direction: .forward, transformType: .complexComplex, ofType: Float.self),
              let inv = try? vDSP.DiscreteFourierTransform<Float>(previous: fwd, count: n, direction: .inverse, transformType: .complexComplex, ofType: Float.self) else {
            return (0, -.infinity)
        }
        let zero = [Float](repeating: 0, count: n)
        func padded(_ x: [Float]) -> [Float] { x + [Float](repeating: 0, count: n - x.count) }
        let (mr, mi) = fwd.transform(real: padded(m), imaginary: zero)
        let (sr, si) = fwd.transform(real: padded(s), imaginary: zero)
        // M · conj(S)
        var xr = vDSP.add(vDSP.multiply(mr, sr), vDSP.multiply(mi, si))
        var xi = vDSP.subtract(vDSP.multiply(mi, sr), vDSP.multiply(mr, si))
        // PHAT-β: partial whitening. Full PHAT (β = 1) lets noise-only bins drown tonal material (pads, sustained chords).
        let mag = vForce.pow(bases: vDSP.add(1e-9, vDSP.hypot(xr, xi)), exponents: [Float](repeating: beta, count: n))
        xr = vDSP.divide(xr, mag)
        xi = vDSP.divide(xi, mag)
        let r = inv.transform(real: xr, imaginary: xi).real

        let minOverlap = max(1, min(s.count, m.count) / 2)
        var best = -Float.infinity, bestLag = 0
        for lag in -(s.count - minOverlap)...max(-(s.count - minOverlap), m.count - minOverlap) {
            // abs handles 180°-inverted PA/mic polarity consistently across coarse, refine, and ncc stages.
            let v = abs(r[lag >= 0 ? lag : n + lag])
            if v > best { best = v; bestLag = lag }
        }
        // Normalize inverse-DFT amplitude by FFT size `n` so chunks with smaller tail FFTs compare fairly.
        return (bestLag, best / Float(n))
    }

    /// Normalized cross-correlation of the overlapping region at `lag` (abs handles 180°-inverted PA/mic polarity).
    static func ncc(master m: [Float], scratch s: [Float], lag: Int) -> Double {
        let s0 = max(0, -lag), s1 = min(s.count, m.count - lag)
        guard s1 - s0 > 16 else { return 0 }
        let a = s[s0..<s1], b = m[(s0 + lag)..<(s1 + lag)]
        let denom = sqrt(Double(vDSP.sumOfSquares(a)) * Double(vDSP.sumOfSquares(b)))
        return denom > 0 ? abs(Double(vDSP.dot(a, b))) / denom : 0
    }

    /// Refines a coarse offset at 48 kHz (±20 ms search) with parabolic sub-sample interpolation.
    /// Reads only the needed 8 s window from both files so long DJ sets stay low-memory.
    static func refine(scratch: URL, master: URL, coarse: Double, span: Double = 8) async throws -> SyncResult {
        let rate = fineRate, w = 960
        let h = 2400
        // Leave ≥25 ms margin past master t = 0 when video starts before the master so negative lags stay searchable.
        let sStart = coarse <= 0 ? (-coarse + 0.025) : 0
        let pad = Double(w + h) / rate + 0.05
        let mFrom = max(0, sStart + coarse - pad)
        let s48 = try await readMono(scratch, sampleRate: rate, from: sStart, upTo: sStart + span)
        let m48 = try await readMono(master, sampleRate: rate, from: mFrom, upTo: sStart + coarse + span + pad)
        let b0 = Int(((sStart + coarse - mFrom) * rate).rounded())  // master index under s48[0]
        let len = min(s48.count, m48.count - (b0 + w))
        guard len > Int(rate * 0.25) else { throw SyncError.noOverlap }
        let sv = s48.prefix(len)

        var scores = [Float](repeating: -.infinity, count: 2 * w + 1)
        for k in -w...w where b0 + k >= 0 {
            scores[k + w] = abs(vDSP.dot(sv, m48[(b0 + k)..<(b0 + k + len)]))
        }
        let bi = scores.indices.max { scores[$0] < scores[$1] }!
        var delta = 0.0
        if bi > 0, bi < scores.count - 1, scores[bi - 1].isFinite, scores[bi + 1].isFinite {
            let (y0, y1, y2) = (Double(scores[bi - 1]), Double(scores[bi]), Double(scores[bi + 1]))
            let d = y0 - 2 * y1 + y2
            if d < 0 { delta = 0.5 * (y0 - y2) / d }
        }
        let j = Double(b0 + bi - w) + delta
        let offset = mFrom + j / rate - sStart

        // Strongest camera transient, for the inspector's zoomed alignment view.
        var result = SyncResult(offset: offset, confidence: 0)
        let i = Int(vDSP.indexOfMaximumMagnitude(sv).0)
        let mj = b0 + bi - w + i
        if i - h >= 0, i + h <= sv.count, mj - h >= 0, mj + h <= m48.count {
            let cam = Array(s48[(i - h)..<(i + h)]), mas = Array(m48[(mj - h)..<(mj + h)])
            result.transientCamera = vDSP.divide(cam, max(vDSP.maximumMagnitude(cam), 1e-6))
            result.transientMaster = vDSP.divide(mas, max(vDSP.maximumMagnitude(mas), 1e-6))
        }
        return result
    }

    /// Full sync of one scratch file against one master.
    static func sync(scratch: URL, master: URL, scratch8k: [Float]? = nil, master8k: [Float]? = nil) async throws -> SyncResult {
        var s = scratch8k ?? [], m = master8k ?? []
        if scratch8k == nil { s = try await readMono(scratch, sampleRate: coarseRate) }
        if master8k == nil { m = try await readMono(master, sampleRate: coarseRate) }
        guard !s.isEmpty, !m.isEmpty else { throw SyncError.noAudio }
        let lag = coarseLag(master: m, scratch: s)
        var r = try await refine(scratch: scratch, master: master, coarse: Double(lag) / coarseRate)
        r.confidence = ncc(master: m, scratch: s, lag: lag)
        return r
    }

    // MARK: Auto-match

    /// Audio files in the masters folder, filename-similar first, then most recent.
    static func candidates(in folder: URL, near name: String, limit: Int = 12) -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let tokens = Set(name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 1 })
        let files = e.compactMap { $0 as? URL }.filter { audioExtensions.contains($0.pathExtension.lowercased()) }
        func score(_ u: URL) -> Int {
            tokens.intersection(u.deletingPathExtension().lastPathComponent.lowercased()
                .split { !$0.isLetter && !$0.isNumber }.map(String.init)).count
        }
        func mtime(_ u: URL) -> Date { (try? u.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast }
        return Array(files.sorted { (score($0), mtime($0)) > (score($1), mtime($1)) }.prefix(limit))
    }

    /// Best candidate above `threshold`, with its 8 kHz PCM for reuse.
    static func autoMatch(scratch8k s: [Float], candidates: [URL], threshold: Double)
        async -> (master: URL, lag: Int, confidence: Double, master8k: [Float])? {
        var best: (URL, Int, Double, [Float])?
        for url in candidates {
            guard let m = try? await readMono(url, sampleRate: coarseRate), !m.isEmpty else { continue }
            let lag = coarseLag(master: m, scratch: s)
            let c = ncc(master: m, scratch: s, lag: lag)
            if c >= threshold, c > (best?.2 ?? 0) { best = (url, lag, c, m) }
        }
        return best
    }

    // MARK: DSP

    /// Two cascaded 2nd-order Butterworth high-passes (24 dB/oct), RBJ cookbook.
    static func highPass(_ x: [Float], cutoff: Double = 250, rate: Double = fineRate) -> [Float] {
        let w0 = 2 * Double.pi * cutoff / rate, c = cos(w0), alpha = sin(w0) / (2 * 0.7071067811865476)
        let a0 = 1 + alpha
        let section = [(1 + c) / 2 / a0, -(1 + c) / a0, (1 + c) / 2 / a0, -2 * c / a0, (1 - alpha) / a0]
        var bq = vDSP.Biquad(coefficients: section + section, channelCount: 1, sectionCount: 2, ofType: Float.self)!
        return bq.apply(input: x)
    }

    /// BS.1770-4 integrated loudness (48 kHz input) and 4× oversampled true peak for a single mono channel.
    static func loudness(_ x: [Float], rate: Double = fineRate) -> (lufs: Double, truePeak: Double) {
        loudness(channels: [x], rate: rate)
    }

    /// BS.1770-4 integrated loudness (48 kHz input) and 4× oversampled true peak across separate channels (no mono-sum inflation).
    static func loudness(channels: [[Float]], rate: Double = fineRate) -> (lufs: Double, truePeak: Double) {
        let valid = channels.filter { !$0.isEmpty }
        guard !valid.isEmpty else { return (-70, -120) }
        let coeffs: [Double] = [1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585,
                                1, -2, 1, -1.99004745483398, 0.99007225036621]
        let weighted = valid.map { x -> [Float] in
            var k = vDSP.Biquad(coefficients: coeffs, channelCount: 1, sectionCount: 2, ofType: Float.self)!
            return k.apply(input: x)
        }
        let n = weighted.map(\.count).min() ?? 0
        let block = Int(0.4 * rate), hop = max(1, block / 4)
        var power: [Double] = []
        var i = 0
        while i + block <= n {
            var sum = 0.0
            for y in weighted { sum += Double(vDSP.meanSquare(y[i..<(i + block)])) }
            power.append(sum)
            i += hop
        }
        func lk(_ p: Double) -> Double { -0.691 + 10 * log10(max(p, 1e-12)) }
        let tp = valid.map(truePeak).max() ?? -120
        let absGated = power.filter { lk($0) > -70 }
        guard !absGated.isEmpty else { return (-70, tp) }
        let rel = lk(absGated.reduce(0, +) / Double(absGated.count)) - 10
        let gated = absGated.filter { lk($0) > rel }
        let final = gated.isEmpty ? absGated : gated
        return (lk(final.reduce(0, +) / Double(final.count)), tp)
    }

    /// dBTP via 4× windowed-sinc polyphase interpolation (avoids 4× zero-stuffed allocation).
    static func truePeak(_ x: [Float]) -> Double {
        guard !x.isEmpty else { return -120 }
        let l = 4, taps = 49
        let h: [Float] = (0..<taps).map { n in
            let t = Double(n - taps / 2) / Double(l)
            let sinc = t == 0 ? 1 : sin(.pi * t) / (.pi * t)
            return Float(sinc * (0.5 - 0.5 * cos(2 * .pi * Double(n) / Double(taps - 1))))
        }
        // Phase 0 is exact original samples (sinc = 1 at 0, 0 at non-zero integers); phases 1..3 are the 3 fractional offsets.
        var peak = vDSP.maximumMagnitude(x)
        let pad = taps / (2 * l) + 1
        var padded = [Float](repeating: 0, count: x.count + 2 * pad)
        padded.replaceSubrange(pad..<(pad + x.count), with: x)
        for phase in 1..<l {
            let sub = stride(from: phase, to: taps, by: l).map { h[$0] }
            guard padded.count >= sub.count else { continue }
            peak = max(peak, vDSP.maximumMagnitude(vDSP.convolve(padded, withKernel: sub)))
        }
        return 20 * log10(max(Double(peak), 1e-6))
    }

    /// `count` samples starting at `start` (may be negative / past the end; zero-padded).
    static func segment(_ x: [Float], start: Int, count: Int) -> [Float] {
        guard count > 0 else { return [] }
        var out = [Float](repeating: 0, count: count)
        let a = max(0, start), b = min(x.count, start + count)
        if a < b { out.replaceSubrange((a - start)..<(b - start), with: x[a..<b]) }
        return out
    }

    /// RMS envelope in `buckets` bins for the waveform lane (max-abs flatlines on brickwalled masters).
    static func peaks(_ x: [Float], buckets: Int) -> [Float] {
        guard buckets > 0 else { return [] }
        return peaks(x, size: max(1, x.count / buckets))
    }

    static func peaks(_ x: [Float], size: Int) -> [Float] {
        guard !x.isEmpty, size > 0 else { return [] }
        return stride(from: 0, to: x.count, by: size).map { vDSP.rootMeanSquare(x[$0..<min(x.count, $0 + size)]) }
    }
}
