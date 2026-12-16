import AVFoundation
import Accelerate
import Testing

/// Deterministic, non-periodic test audio that can be evaluated at any sample rate:
/// sine partials with random bursty envelopes, so 44.1 kHz and 48 kHz renders are the same continuous signal.
struct SyntheticAudio {
    var partials: [(f: Double, phase: Double, bursts: [Double])] = []

    init(seed: UInt64 = 7) {
        var s = seed
        func rand() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 11) / Double(1 << 53) }
        for _ in 0..<40 {
            partials.append((80 + rand() * 3400, rand() * 2 * .pi, (0..<8).map { _ in rand() * 30 - 2 }))
        }
    }

    /// Samples for t = start + i / rate.
    func render(rate: Double, start: Double, seconds: Double) -> [Float] {
        let n = Int(seconds * rate)
        let t = (0..<n).map { start + Double($0) / rate }
        var out = [Double](repeating: 0, count: n)
        for p in partials {
            let wave = vForce.sin(vDSP.add(p.phase, vDSP.multiply(2 * .pi * p.f, t)))
            var env = [Double](repeating: 0, count: n)
            for c in p.bursts {
                let z = vDSP.multiply(1 / 0.25, vDSP.add(-c, t))
                env = vDSP.add(env, vForce.exp(vDSP.multiply(-1, vDSP.square(z))))
            }
            out = vDSP.add(out, vDSP.multiply(wave, env))
        }
        // Silence before t = 0 (master start).
        for i in t.indices where t[i] < 0 { out[i] = 0 }
        return vDSP.doubleToFloat(vDSP.multiply(0.05, out))
    }
}

private func writeWAV(_ x: [Float], rate: Double, to url: URL) throws {
    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                                   AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
    let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(x.count))!
    buf.frameLength = AVAudioFrameCount(x.count)
    x.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
    try file.write(from: buf)
}

private func tempDir() -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("syncopate-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

struct AudioSyncEngineTests {
    let audio = SyntheticAudio()

    /// 44.1 kHz master vs 48 kHz "camera" scratch (attenuated + noisy): offset recovered within 1 ms.
    @Test(arguments: [7.3456, 0.8123, -1.5, -1.5004]) func recoversKnownOffset(offset: Double) async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let master = dir.appendingPathComponent("master.wav"), scratch = dir.appendingPathComponent("scratch.wav")
        try writeWAV(audio.render(rate: 44100, start: 0, seconds: 24), rate: 44100, to: master)

        var cam = audio.render(rate: 48000, start: offset, seconds: 9)
        var rng = SystemRandomNumberGenerator()
        cam = cam.map { $0 * 0.6 + Float.random(in: -0.004...0.004, using: &rng) }
        try writeWAV(cam, rate: 48000, to: scratch)

        let r = try await AudioSyncEngine.sync(scratch: scratch, master: master)
        let errMs = abs(r.offset - offset) * 1000
        print("offset \(offset) → \(r.offset)  err \(String(format: "%.4f", errMs)) ms  conf \(String(format: "%.2f", r.confidence))")
        #expect(errMs <= 1.0)
        #expect(r.confidence > 0.5)
    }

    @Test func resamples441To48k() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("tone.wav")
        try writeWAV(audio.render(rate: 44100, start: 0, seconds: 3), rate: 44100, to: url)
        let x = try await AudioSyncEngine.readMono(url, sampleRate: 48000)
        #expect(abs(x.count - 144_000) <= 64)
        // The 48 kHz read matches a native 48 kHz render of the same signal.
        let ref = audio.render(rate: 48000, start: 0, seconds: 3)
        let n = min(x.count, ref.count) - 2000
        // Resampler group delay is a sample or two (≪ 1 ms); the best match within ±4 samples must be near-identical.
        let ncc = (-4...4).map { AudioSyncEngine.ncc(master: Array(ref.prefix(n)), scratch: Array(x.prefix(n)), lag: $0) }.max()!
        #expect(ncc > 0.98)
    }

    @Test func unrelatedAudioScoresLow() {
        let a = SyntheticAudio(seed: 1).render(rate: 8000, start: 0, seconds: 20)
        let b = SyntheticAudio(seed: 99).render(rate: 8000, start: 0, seconds: 6)
        let lag = AudioSyncEngine.coarseLag(master: a, scratch: b)
        #expect(AudioSyncEngine.ncc(master: a, scratch: b, lag: lag) < 0.15)
    }

    @Test func loudnessOfFullScaleSine() {
        // 997 Hz sine at −20 dBFS peak: BS.1770 reads ≈ −23.01 LUFS mono, ≈ −20.00 LUFS stereo (in-phase or inverted).
        let w = 2 * Double.pi * 997 / 48000
        let x: [Float] = (0..<240_000).map { i in Float(0.1 * sin(w * Double(i))) }
        let neg = x.map { -$0 }
        let (monoLufs, monoTP) = AudioSyncEngine.loudness(x)
        #expect(abs(monoLufs - -23.01) < 0.3)
        #expect(abs(monoTP - -20.0) < 0.2)
        let (stereoLufs, stereoTP) = AudioSyncEngine.loudness(channels: [x, x])
        #expect(abs(stereoLufs - -20.0) < 0.3)
        #expect(abs(stereoTP - -20.0) < 0.2)
        let (invertedLufs, _) = AudioSyncEngine.loudness(channels: [x, neg])
        #expect(abs(invertedLufs - -20.0) < 0.3)
    }

    @Test func stereoWAVLoudnessDoesNotDoubleCountGain() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("stereo.wav")
        let w = 2 * Double.pi * 997 / 48000
        let n = 144_000
        let sine: [Float] = (0..<n).map { i in Float(0.1 * sin(w * Double(i))) }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000.0, AVNumberOfChannelsKey: 2,
                                       AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(n))!
            buf.frameLength = AVAudioFrameCount(n)
            sine.withUnsafeBufferPointer { ptr in
                buf.floatChannelData![0].update(from: ptr.baseAddress!, count: n)
                buf.floatChannelData![1].update(from: ptr.baseAddress!, count: n)
            }
            try file.write(from: buf)
        }

        let channels = try await AudioSyncEngine.readChannels(url, sampleRate: 48000, from: 0, upTo: 3)
        #expect(channels.count == 2)
        let (lufs, tp) = AudioSyncEngine.loudness(channels: channels)
        #expect(abs(lufs - -20.0) < 0.3)
        #expect(abs(tp - -20.0) < 0.2)
    }

    @Test func chunkedCoarseLagFindsOffsetInLongMaster() {
        // >131s at 8 kHz triggers chunked overlap-add; place the match inside the shorter tail chunk with non-zero earlier audio.
        let totalSamples = (1 << 20) + 120_000
        var master = [Float](repeating: 0, count: totalSamples)
        let filler = SyntheticAudio(seed: 11).render(rate: 8000, start: 0, seconds: 20)
        for offset in stride(from: 0, to: totalSamples - filler.count, by: filler.count) {
            master.replaceSubrange(offset..<(offset + filler.count), with: filler)
        }
        let snippet = SyntheticAudio(seed: 42).render(rate: 8000, start: 0, seconds: 6)
        let targetLag = totalSamples - snippet.count - 4000  // inside the short tail chunk
        master.replaceSubrange(targetLag..<(targetLag + snippet.count), with: snippet)
        let lag = AudioSyncEngine.coarseLag(master: master, scratch: snippet)
        #expect(abs(lag - targetLag) <= 2)
    }
}

@Test func manualMusicLinkWorksWithoutCameraAudio() async throws {
    let folder = tempDir()
    defer { try? FileManager.default.removeItem(at: folder) }
    let master = folder.appendingPathComponent("live.wav")
    try writeWAV(SyntheticAudio().render(rate: 44100, start: 2, seconds: 2), rate: 44100, to: master)
    let result = await ClipPipeline.run(folder.appendingPathComponent("no-mic.mov"), duration: 2, master: master) { _ in }
    #expect(result.masterPath == master.path)
    #expect(result.offset == 0)
    #expect(!result.peaks.isEmpty)
}

@Test func captionWindowMatchesFullDecodeAtBothSpeechRates() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("music.wav")
    try writeWAV(SyntheticAudio().render(rate: 44100, start: 1, seconds: 4), rate: 44100, to: url)
    for rate in [16000.0, 48000.0] {
        let full = try await AudioSyncEngine.readMono(url, sampleRate: rate)
        for start in [-0.25, 1.75] {
            let window = try await AudioSyncEngine.readMono(url, sampleRate: rate, from: start, upTo: start + 1)
            let reference = AudioSyncEngine.segment(full, start: Int(start * rate), count: Int(rate))
            #expect(window == reference)
        }
    }
}
