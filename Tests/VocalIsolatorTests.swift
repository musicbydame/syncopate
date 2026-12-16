import AVFoundation
import Accelerate
import Foundation
import Testing

@Test func vocalIsolatorPreservesCenterAndAttenuatesSideAccompaniment() {
    let sr = 24_000.0
    let n = Int(sr * 1.0)
    // Segment 1 (0..0.5 s): Center-panned 1 kHz vocal tone (L == R)
    // Segment 2 (0.5..1.0 s): Hard-panned stereo accompaniment (L == -R, pure side energy)
    var left = [Float](repeating: 0, count: n)
    var right = [Float](repeating: 0, count: n)
    let half = n / 2
    for i in 0..<half {
        let s = Float(sin(2 * .pi * 1000 * Double(i) / sr) * 0.5)
        left[i] = s
        right[i] = s
    }
    for i in half..<n {
        let s = Float(sin(2 * .pi * 1000 * Double(i) / sr) * 0.5)
        left[i] = s
        right[i] = -s
    }

    let isolated = VocalIsolator.isolateCenterVocals(channels: [left, right], sampleRate: sr)
    #expect(isolated.count == n)

    let centerSlice = Array(isolated[(n / 10)..<(half - n / 10)])
    let sideSlice = Array(isolated[(half + n / 10)..<(n - n / 10)])
    let centerRMS = vDSP.rootMeanSquare(centerSlice)
    let sideRMS = vDSP.rootMeanSquare(sideSlice)
    #expect(centerRMS > 0.3)
    #expect(sideRMS < centerRMS * 0.05)  // > 26 dB rejection of pure stereo side energy
}

@Test func vocalIsolatorAttenuatesSubBassBelowVocalBand() {
    let sr = 24_000.0
    let n = Int(sr * 1.0)
    // 55 Hz kick/sub-bass vs 1 kHz vocal tone of equal amplitude in mono
    var sub = [Float](repeating: 0, count: n)
    var mid = [Float](repeating: 0, count: n)
    for i in 0..<n {
        sub[i] = Float(sin(2 * .pi * 55 * Double(i) / sr) * 0.5)
        mid[i] = Float(sin(2 * .pi * 1000 * Double(i) / sr) * 0.5)
    }
    // Mix them together in separate halves so peak normalization shares the same scale.
    let combined = sub + mid
    let isolated = VocalIsolator.isolateCenterVocals(channels: [combined], sampleRate: sr)
    let subOut = Array(isolated[(n / 4)..<(3 * n / 4)])
    let midOut = Array(isolated[(n + n / 4)..<(n + 3 * n / 4)])
    let subRMS = vDSP.rootMeanSquare(subOut)
    let midRMS = vDSP.rootMeanSquare(midOut)
    #expect(midRMS > 0.3)
    #expect(subRMS < midRMS * 0.20)  // > 14 dB sub-bass attenuation
}

@Test func vocalIsolatorWritesCachedWAVStemFromStereoFile() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("syncopate-vocal-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let wavURL = dir.appendingPathComponent("mix.wav")
    let sr = 48_000.0
    let frames = AVAudioFrameCount(Int(sr * 0.6))
    let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
    let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames)!
    buf.frameLength = frames
    for i in 0..<Int(frames) {
        let vocal = Float(sin(2 * .pi * 880 * Double(i) / sr) * 0.4)
        buf.floatChannelData![0][i] = vocal
        buf.floatChannelData![1][i] = vocal
    }
    do {
        let f = try AVAudioFile(forWriting: wavURL, settings: fmt.settings)
        try f.write(from: buf)
    }

    let result = try await VocalIsolator.isolateToCache(from: wavURL, preferDemucs: false)
    defer { try? FileManager.default.removeItem(at: result.url) }
    #expect(result.method == .centerFocus)
    #expect(FileManager.default.fileExists(atPath: result.url.path))
    let readBack = try await AudioSyncEngine.readMono(result.url, sampleRate: 24_000)
    #expect(readBack.count > 10_000)
}
