import Foundation
import Testing

@Test func multicamBeatCutAlternatesAnglesAndDoublesOnDrop() {
    let a1 = MulticamAngle(url: URL(fileURLWithPath: "/tmp/cam1.mov"), duration: 24, aspect: 9.0 / 16.0, offset: 10.0, confidence: 0.9)
    let a2 = MulticamAngle(url: URL(fileURLWithPath: "/tmp/cam2.mov"), duration: 20, aspect: 9.0 / 16.0, offset: 12.0, confidence: 0.85)
    let a3 = MulticamAngle(url: URL(fileURLWithPath: "/tmp/cam3.mov"), duration: 18, aspect: 16.0 / 9.0, offset: 14.0, confidence: 0.88)

    // 120 BPM (0.5 s per beat) across master 10…34 s, drop at 22 s.
    let beats = stride(from: 10.0, through: 34.0, by: 0.5).map { $0 }
    let grid = BeatGrid(bpm: 120, beats: beats, drop: 22.0)

    let (project, origin) = MulticamSync.buildBeatCutProject(
        angles: [a1, a2, a3],
        master: URL(fileURLWithPath: "/tmp/master.wav"),
        masterDuration: 180,
        grid: grid,
        pacing: .fourBars,
        doubleOnDrop: true
    )

    #expect(origin == 10.0)
    let audio = project.clips.first { !$0.hasVideo }
    #expect(audio?.path == "/tmp/master.wav")
    #expect(audio != nil && abs(audio!.sourceIn - 10.0) < 1e-6)

    let v1 = project.clips.filter { $0.hasVideo && $0.track == 0 }.sorted { $0.start < $1.start }
    #expect(v1.count >= 4)
    // Consecutive cuts switch cameras whenever multiple angles overlap.
    let distinctPaths = Set(v1.map(\.path))
    #expect(distinctPaths.count == 3)
    // Cuts after the drop (timeline t = 12s) are shorter (4 beats = 2s) than pre-drop (16 beats = 8s).
    let preDrop = v1.first { $0.start < 2 }!
    let postDrop = v1.first { $0.start >= 12 }!
    #expect(postDrop.length < preDrop.length)
}
