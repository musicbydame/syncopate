import AVFoundation
import Foundation
import Testing

@Test func audioReelBeatPulsePeaksOnBeatAndDecays() {
    let beats = [1.0, 1.5, 2.0]
    #expect(AudioReelGenerator.beatPulse(at: 0.5, beats: beats) == 0)
    let onBeat = AudioReelGenerator.beatPulse(at: 1.0, beats: beats)
    #expect(abs(onBeat - 1.0) < 1e-6)
    let after100ms = AudioReelGenerator.beatPulse(at: 1.1, beats: beats)
    let after250ms = AudioReelGenerator.beatPulse(at: 1.25, beats: beats)
    #expect(after100ms < onBeat && after250ms < after100ms && after250ms > 0)
    // Next beat resets pulse back to 1.0
    #expect(abs(AudioReelGenerator.beatPulse(at: 1.5, beats: beats) - 1.0) < 1e-6)
}

@Test func audioReelVisualizerBarsTrackEnergyAndStayBounded() {
    let quiet = [Float](repeating: 0.0, count: 120)
    let loud = [Float](repeating: 0.95, count: 120)
    let qBars = AudioReelGenerator.visualizerBars(at: 1.0, peaks: quiet, peaksRate: 30, barCount: 32)
    let lBars = AudioReelGenerator.visualizerBars(at: 1.0, peaks: loud, peaksRate: 30, barCount: 32)
    #expect(qBars.count == 32 && lBars.count == 32)
    #expect(qBars.allSatisfy { $0 >= 0.08 && $0 <= 1.0 })
    #expect(lBars.allSatisfy { $0 >= 0.08 && $0 <= 1.0 })
    #expect(lBars[16] > qBars[16] + 0.5)
}

@Test func audioReelGeneratorRendersPlayableMP4WithAudioAndVideo() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("syncopate-audioreel-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    // Write a 1.2 s 48 kHz stereo test WAV.
    let wavURL = dir.appendingPathComponent("promo.wav")
    let sr = 48_000.0
    let frames = AVAudioFrameCount(Int(sr * 1.2))
    let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
    let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buf.frameLength = frames
    for ch in 0..<2 {
        let ptr = buf.floatChannelData![ch]
        for i in 0..<Int(frames) {
            ptr[i] = Float(sin(2 * .pi * 220 * Double(i) / sr) * 0.35)
        }
    }
    do {
        let file = try AVAudioFile(forWriting: wavURL, settings: format.settings)
        try file.write(from: buf)
    }

    let outURL = dir.appendingPathComponent("promo-reel.mp4")
    let opts = AudioReelOptions(
        audioURL: wavURL,
        coverURL: nil,
        title: "Test Track",
        artist: "Syncopate",
        startTime: 0,
        duration: 1.0,
        fps: 24,
        size: CGSize(width: 540, height: 960)
    )
    let rendered = try await AudioReelGenerator.generate(opts, to: outURL) { _ in }
    #expect(FileManager.default.fileExists(atPath: rendered.path))

    let asset = AVURLAsset(url: rendered)
    let vTracks = try await asset.loadTracks(withMediaType: .video)
    let aTracks = try await asset.loadTracks(withMediaType: .audio)
    #expect(vTracks.count == 1)
    #expect(aTracks.count == 1)
    let size = try await vTracks[0].load(.naturalSize)
    #expect(size == CGSize(width: 540, height: 960))
}
