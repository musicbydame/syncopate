import Accelerate

struct BeatGrid: Codable, Sendable, Hashable {
    var bpm: Double
    var beats: [Double]
    var drop: Double?
}

/// Candidate highlight window for one-click Best Reel Cut trimming.
struct ReelCutCandidate: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var start: Double
    var end: Double
    var score: Double
    var duration: Double { max(0, end - start) }
}

/// Spectral-flux onsets → comb-filter tempo + phase → beat times; low-end energy rise → drop.
enum BeatGridAnalyzer {
    static func analyze(_ x: [Float], sampleRate sr: Double, minBPM: Double = 85, maxBPM: Double = 175) -> BeatGrid? {
        var n = 256
        while Double(n) < sr * 0.05 { n <<= 1 }
        let hop = n / 8
        guard x.count > n * 8 else { return nil }
        let frames = (x.count - n) / hop + 1
        let fps = sr / Double(hop)
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
        let dft = try! vDSP.DiscreteFourierTransform(previous: nil, count: n, direction: .forward,
                                                     transformType: .complexComplex, ofType: Float.self)
        let zero = [Float](repeating: 0, count: n)
        let lowBins = max(2, Int(150 / (sr / Double(n))))
        var prev = [Float](repeating: 0, count: n / 2)
        var flux = [Float](repeating: 0, count: frames)
        var low = [Float](repeating: 0, count: frames)
        for f in 0..<frames {
            let (re, im) = dft.transform(real: vDSP.multiply(x[(f * hop)..<(f * hop + n)], window), imaginary: zero)
            let mag = vDSP.hypot(re[0..<(n / 2)], im[0..<(n / 2)])
            low[f] = vDSP.sumOfSquares(mag[1...lowBins])
            let comp = vForce.log(vDSP.add(1, vDSP.multiply(100, mag)))
            flux[f] = vDSP.sum(vDSP.clip(vDSP.subtract(comp, prev), to: 0...Float.greatestFiniteMagnitude))
            prev = comp
        }

        // Remove the slow trend (~0.25 s moving mean), half-wave rectify.
        let half = max(1, Int(fps * 0.125))
        var cum = [Float](repeating: 0, count: frames + 1)
        for i in 0..<frames { cum[i + 1] = cum[i] + flux[i] }
        let env: [Float] = (0..<frames).map { i in
            let a = max(0, i - half), b = min(frames, i + half + 1)
            return max(0, flux[i] - (cum[b] - cum[a]) / Float(b - a))
        }

        func value(_ p: Double) -> Float {
            let i = Int(p), t = Float(p - Double(i))
            return i + 1 < frames ? env[i] * (1 - t) + env[i + 1] * t : 0
        }
        /// Mean onset strength on a grid with this period, best phase.
        func comb(_ period: Double, phaseStep: Double) -> (score: Float, phase: Double) {
            var best: (Float, Double) = (-1, 0)
            var phase = 0.0
            while phase < period {
                var s: Float = 0, c = 0
                var t = phase
                while t < Double(frames - 1) { s += value(t); c += 1; t += period }
                if c > 0, s / Float(c) > best.0 { best = (s / Float(c), phase) }
                phase += phaseStep
            }
            return best
        }
        func period(_ bpm: Double) -> Double { 60 * fps / bpm }

        guard minBPM > 0, minBPM <= maxBPM else { return nil }
        let scores = stride(from: minBPM, through: maxBPM, by: 0.5).map { ($0, comb(period($0), phaseStep: 1).score) }
        guard var (bpm, top) = scores.max(by: { $0.1 < $1.1 }), top > 0.15 else { return nil }
        // Half-time scores the same on a pure on-beat pattern; prefer the double tempo when it is nearly as strong (e.g. 174 DnB).
        if let double = scores.first(where: { abs($0.0 - bpm * 2) < 0.26 }), double.1 >= 0.9 * top { (bpm, top) = double }
        let fineScores = stride(from: bpm - 0.6, through: bpm + 0.6, by: 0.02).map { ($0, comb(period($0), phaseStep: 0.5).score) }
        bpm = fineScores.max { $0.1 < $1.1 }?.0 ?? bpm
        let p = period(bpm)
        let phase = comb(p, phaseStep: 0.25).phase

        // Log-compressed flux peaks while the onset is still entering the window (~84% in), not at its centre.
        // Calibrated on synthetic hats/kicks (BeatGridAnalyzerTests); recheck against real stems if grids drift.
        let latency = 0.84 * Double(n) / sr
        var beats: [Double] = []
        var t = phase
        while t < Double(frames - 1) { beats.append(t / fps + latency); t += p }

        // Drop: the beat where mean low-end energy over the next W beats rises meaningfully above the previous W.
        let perBeat: [Float] = beats.indices.map { i in
            let a = Int(beats[i] * fps - latency * fps), b = i + 1 < beats.count ? Int(beats[i + 1] * fps - latency * fps) : frames
            return vDSP.mean(low[max(0, min(a, frames - 1))..<max(min(b, frames), max(0, min(a, frames - 1)) + 1)])
        }
        let w = min(16, perBeat.count / 4)
        var drop: Double?
        if w >= 2 {
            var bestScore: Float = 0
            for i in w...(perBeat.count - w) {
                let before = vDSP.mean(perBeat[(i - w)..<i])
                let after = vDSP.mean(perBeat[i..<(i + w)])
                let score = after - before
                if score > bestScore && after > before * 1.35 + 1e-4 {
                    bestScore = score
                    drop = beats[i]
                }
            }
        }
        return BeatGrid(bpm: (bpm * 10).rounded() / 10, beats: beats, drop: drop)
    }

    /// Ranks up to 3 highlight windows (Drop Cut, Full Build, Vocal/Peak Energy) snapped to the beat grid when available.
    static func suggestCuts(duration: Double, grid: BeatGrid?, peaks: [Float], peaksRate: Double?,
                            offset: Double, nudge: Double, captions: [CaptionLine]) -> [ReelCutCandidate] {
        guard duration.isFinite, duration >= 3 else { return [] }
        let shift = nudge
        let beats = (grid?.beats ?? []).map { $0 - shift }.filter { $0 >= 0 && $0 <= duration }
        let drop = grid?.drop.map { $0 - shift }.flatMap { ($0 >= 0 && $0 <= duration) ? $0 : nil }

        func snap(_ t: Double) -> Double {
            let clamped = min(max(0, t), duration)
            guard let nearest = beats.min(by: { abs($0 - clamped) < abs($1 - clamped) }),
                  abs(nearest - clamped) <= 0.6 else { return clamped }
            return nearest
        }

        func window(around center: Double, target: Double, preRatio: Double) -> (Double, Double) {
            let len = min(target, duration)
            var s = max(0, center - len * preRatio)
            var e = min(duration, s + len)
            if e - s < len { s = max(0, e - len) }
            let ss = snap(s)
            let se = max(ss + min(3, duration - ss), snap(e))
            return (ss, min(duration, se))
        }

        var raw: [ReelCutCandidate] = []

        // 1. Drop Cut (~16s: ~4s buildup into the drop + payoff)
        if let drop {
            let (s15, e15) = window(around: drop, target: 16, preRatio: 0.28)
            raw.append(ReelCutCandidate(id: "drop-cut", title: "Drop Cut · \(Int((e15 - s15).rounded()))s", start: s15, end: e15, score: 1.0))

            if duration >= 22 {
                let (s30, e30) = window(around: drop, target: 30, preRatio: 0.35)
                if abs(s30 - s15) > 2 || abs(e30 - e15) > 4 {
                    raw.append(ReelCutCandidate(id: "full-build", title: "Full Build · \(Int((e30 - s30).rounded()))s", start: s30, end: e30, score: 0.85))
                }
            }
        }

        // 2. Vocal Hook (densest captioned span, ~15–22s)
        if !captions.isEmpty {
            let target = min(18, duration)
            var bestScore = 0.0
            var bestStart = 0.0
            for line in captions {
                let s = max(0, min(line.start - 0.4, duration - target))
                let e = min(duration, s + target)
                let wordCount = captions.reduce(0) { acc, l in
                    acc + l.words.filter { $0.start >= s && $0.end <= e }.count
                }
                let score = Double(wordCount)
                if score > bestScore { bestScore = score; bestStart = s }
            }
            if bestScore >= 4 {
                let s = snap(bestStart)
                let e = min(duration, max(s + min(3, duration - s), snap(min(duration, s + target))))
                raw.append(ReelCutCandidate(id: "vocal-hook", title: "Vocal Hook · \(Int((e - s).rounded()))s", start: s, end: e, score: 0.9))
            }
        }

        // 3. Peak Energy (~15s highest RMS window from waveform peaks)
        let clipPeaks: [Float] = {
            guard !peaks.isEmpty else { return [] }
            if let rate = peaksRate, rate > 0 {
                let startIdx = Int(((offset + nudge) * rate).rounded())
                let count = max(1, Int((duration * rate).rounded()))
                return AudioSyncEngine.segment(peaks, start: startIdx, count: count)
            }
            return peaks
        }()

        if clipPeaks.count >= 8 {
            let target = min(15, duration)
            let binsPerSec = Double(clipPeaks.count) / duration
            let winBins = max(1, min(clipPeaks.count, Int((target * binsPerSec).rounded())))
            var prefix = [Double](repeating: 0, count: clipPeaks.count + 1)
            for i in clipPeaks.indices { prefix[i + 1] = prefix[i] + Double(clipPeaks[i]) }
            var bestSum = -1.0, bestIdx = 0
            for i in 0...(clipPeaks.count - winBins) {
                let sum = prefix[i + winBins] - prefix[i]
                if sum > bestSum { bestSum = sum; bestIdx = i }
            }
            let s = snap(Double(bestIdx) / binsPerSec)
            let e = min(duration, max(s + min(3, duration - s), snap(min(duration, s + target))))
            raw.append(ReelCutCandidate(id: "peak-energy", title: "Peak Energy · \(Int((e - s).rounded()))s", start: s, end: e, score: 0.78))
        }

        // Deduplicate heavily overlapping windows (>75% IoU) while keeping highest-scored first.
        var picked: [ReelCutCandidate] = []
        for cand in raw.sorted(by: { $0.score > $1.score }) {
            let overlaps = picked.contains { existing in
                let inter = max(0, min(existing.end, cand.end) - max(existing.start, cand.start))
                let union = max(0.001, max(existing.end, cand.end) - min(existing.start, cand.start))
                return inter / union > 0.75
            }
            if !overlaps { picked.append(cand) }
            if picked.count == 3 { break }
        }
        return picked
    }
}
