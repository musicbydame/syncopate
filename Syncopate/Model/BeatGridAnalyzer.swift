import Accelerate

struct BeatGrid: Codable, Sendable, Hashable {
    var bpm: Double
    var beats: [Double]
    var drop: Double?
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

        let scores = stride(from: minBPM, through: maxBPM, by: 0.5).map { ($0, comb(period($0), phaseStep: 1).score) }
        var (bpm, top) = scores.max { $0.1 < $1.1 }!
        // Half-time scores the same on a pure on-beat pattern; prefer the double tempo when it is nearly as strong (e.g. 174 DnB).
        if let double = scores.first(where: { abs($0.0 - bpm * 2) < 0.26 }), double.1 >= 0.9 * top { (bpm, top) = double }
        bpm = stride(from: bpm - 0.6, through: bpm + 0.6, by: 0.02).max { comb(period($0), phaseStep: 0.5).score < comb(period($1), phaseStep: 0.5).score }!
        let p = period(bpm)
        let phase = comb(p, phaseStep: 0.25).phase

        // Log-compressed flux peaks while the onset is still entering the window (~84% in), not at its centre.
        // Calibrated on synthetic hats/kicks (BeatGridAnalyzerTests); recheck against real stems if grids drift.
        let latency = 0.84 * Double(n) / sr
        var beats: [Double] = []
        var t = phase
        while t < Double(frames - 1) { beats.append(t / fps + latency); t += p }

        // Drop: the beat where mean low-end energy over the next W beats most exceeds the previous W.
        let perBeat: [Float] = beats.indices.map { i in
            let a = Int(beats[i] * fps - latency * fps), b = i + 1 < beats.count ? Int(beats[i + 1] * fps - latency * fps) : frames
            return vDSP.mean(low[max(0, min(a, frames - 1))..<max(min(b, frames), max(0, min(a, frames - 1)) + 1)])
        }
        let w = min(16, perBeat.count / 4)
        var drop: Double?
        if w >= 2 {
            var bestScore: Float = 0
            for i in w...(perBeat.count - w) {
                let score = vDSP.mean(perBeat[i..<(i + w)]) - vDSP.mean(perBeat[(i - w)..<i])
                if score > bestScore { bestScore = score; drop = beats[i] }
            }
        }
        return BeatGrid(bpm: (bpm * 10).rounded() / 10, beats: beats, drop: drop)
    }
}
