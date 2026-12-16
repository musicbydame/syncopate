import Foundation
import Testing

/// 128 BPM, 64 s at 8 kHz: hats on every beat throughout, kick + sub bass from beat 64 (the drop).
private func synthTrack(bpm: Double = 128, first: Double = 0.1, dropBeat: Int = 64, seconds: Double = 64, sr: Double = 8000) -> (x: [Float], beats: [Double]) {
    let period = 60 / bpm
    var x = [Float](repeating: 0, count: Int(seconds * sr))
    var beats: [Double] = []
    var rng: UInt64 = 42
    func noise() -> Float { rng = rng &* 6364136223846793005 &+ 1; return Float(Int64(bitPattern: rng >> 1) % 2000) / 1000 - 1 }
    var b = 0
    while first + Double(b) * period < seconds - 0.5 {
        let t0 = first + Double(b) * period
        beats.append(t0)
        let i0 = Int(t0 * sr)
        for k in 0..<Int(0.03 * sr) {  // hat: 30 ms noise burst
            x[i0 + k] += 0.25 * noise() * Float(exp(-Double(k) / (0.008 * sr)))
        }
        if b >= dropBeat {  // kick + sustained sub
            for k in 0..<Int(period * sr) where i0 + k < x.count {
                let t = Double(k) / sr
                x[i0 + k] += Float(0.8 * sin(2 * .pi * (55 + 90 * exp(-t / 0.02)) * t) * exp(-t / 0.15) + 0.3 * sin(2 * .pi * 45 * t))
            }
        }
        b += 1
    }
    return (x, beats)
}

struct BeatGridAnalyzerTests {
    @Test func bpmBeatsAndDrop() throws {
        let (x, truth) = synthTrack()
        let grid = try #require(BeatGridAnalyzer.analyze(x, sampleRate: 8000))
        print("bpm \(grid.bpm)  beats \(grid.beats.count)  drop \(grid.drop ?? -1)")
        #expect(abs(grid.bpm - 128) <= 1)

        let errors = truth.map { t in grid.beats.map { abs($0 - t) }.min()! }.sorted()
        print("median beat error \(errors[errors.count / 2] * 1000) ms")
        #expect(errors[errors.count / 2] < 0.02)

        let drop = try #require(grid.drop)
        #expect(abs(drop - truth[64]) < 0.1)
    }

    @Test(arguments: [100.0, 140.0, 174.0]) func otherTempos(bpm: Double) throws {
        let (x, _) = synthTrack(bpm: bpm, dropBeat: 1000, seconds: 40)
        let grid = try #require(BeatGridAnalyzer.analyze(x, sampleRate: 8000))
        #expect(abs(grid.bpm - bpm) <= 1)
    }

    @Test func suggestCutsAnchorsAroundDropAndStaysInBounds() throws {
        let (x, _) = synthTrack(bpm: 128, dropBeat: 64, seconds: 64)
        let grid = try #require(BeatGridAnalyzer.analyze(x, sampleRate: 8000))
        let drop = try #require(grid.drop)
        let peaks = AudioSyncEngine.peaks(x, buckets: 640)
        let cuts = BeatGridAnalyzer.suggestCuts(
            duration: 64, grid: grid, peaks: peaks, peaksRate: nil, offset: 0, nudge: 0, captions: []
        )
        #expect(!cuts.isEmpty)
        let dropCut = try #require(cuts.first { $0.id == "drop-cut" })
        #expect(dropCut.start >= 0 && dropCut.end <= 64)
        #expect(dropCut.start < drop && dropCut.end > drop)
        #expect(dropCut.duration >= 12 && dropCut.duration <= 20)
    }

    @Test func silentAudioReturnsNilAndFlatTrackHasNoFalseDrop() throws {
        let silence = [Float](repeating: 0, count: 8000 * 15)
        #expect(BeatGridAnalyzer.analyze(silence, sampleRate: 8000) == nil)

        // Constant kick+hats with no drop should detect tempo cleanly without fabricating a drop.
        let (flat, _) = synthTrack(bpm: 124, dropBeat: 0, seconds: 40)
        let grid = try #require(BeatGridAnalyzer.analyze(flat, sampleRate: 8000))
        #expect(abs(grid.bpm - 124) <= 1)
        #expect(grid.drop == nil)
    }
}
