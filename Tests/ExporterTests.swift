import AVFoundation
import Foundation
import Testing

@Test func exporterFreeURLAppendsSuffixInsteadOfClobbering() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("syncopate-exp-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let first = Exporter.freeURL(in: dir, base: "Demo reel", ext: "mp4")
    #expect(first.lastPathComponent == "Demo reel.mp4")
    try Data("v1".utf8).write(to: first)

    let second = Exporter.freeURL(in: dir, base: "Demo reel", ext: "mp4")
    #expect(second.lastPathComponent == "Demo reel 2.mp4")
    try Data("v2".utf8).write(to: second)

    let third = Exporter.freeURL(in: dir, base: "Demo reel", ext: "mp4")
    #expect(third.lastPathComponent == "Demo reel 3.mp4")
}

@Test func exporterPreservesExistingFileWhenRenderFails() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("syncopate-exp-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let existing = dir.appendingPathComponent("keep.mp4")
    try Data("good-export".utf8).write(to: existing)

    let empty = AVMutableComposition()
    let video = AVMutableVideoComposition()
    video.renderSize = CGSize(width: 1080, height: 1920)
    video.frameDuration = CMTime(value: 1, timescale: 30)

    do {
        try await Exporter.render(.init(asset: empty, video: video, audio: nil),
                                  timeRange: CMTimeRange(start: .zero, duration: CMTime(seconds: 1, preferredTimescale: 600)),
                                  settings: ExportSettings(), to: existing) { _ in }
    } catch {
        // Expected to fail on empty composition with no tracks
    }

    let kept = try Data(contentsOf: existing)
    #expect(String(decoding: kept, as: UTF8.self) == "good-export")
}

@Test func platformPresetsConfigureAspectAndMatchSourceFPS() {
    var s = ExportSettings()
    s.apply(.feed4x5)
    #expect(s.size(landscape: false) == CGSize(width: 1080, height: 1350))
    #expect(s.resolvedFPS(source: 23.976) == 24)
    #expect(s.resolvedFPS(source: 59.94) == 60)

    s.apply(.shorts)
    #expect(s.size(landscape: false) == CGSize(width: 1080, height: 1920))
    #expect(s.resolvedFPS(source: 24) == 60)
}
