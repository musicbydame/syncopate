import CoreGraphics
import Foundation
import Testing

private func clip(_ track: Int, _ start: Double, _ length: Double) -> TrackClip {
    TrackClip(path: "/x.mov", track: track, start: start, sourceIn: 0, length: length, sourceDuration: length)
}

@Test func roughCutCentersExcerptsAndPreservesShortShots() {
    let long = TrackClip.roughCutShot(path: "long.mov", duration: 9)
    #expect(long.sourceIn == 3 && long.length == 3)
    let short = TrackClip.roughCutShot(path: "short.mov", duration: 1)
    #expect(short.sourceIn == 0 && short.length == 1)
}

@Test func insertBumpsToAFreeTrackAndSplitKeepsSourceTime() {
    var p = Project()
    p.insert(clip(0, 0, 10))
    p.insert(clip(0, 5, 4))  // overlaps V1, lands on V2
    #expect(p.clips[1].track == 1)
    p.insert(clip(0, 10, 3))  // butts up against the first: fits on V1
    #expect(p.clips[2].track == 0)

    let right = p.split(p.clips[0].id, at: 4)!
    let l = p.clips[0], r = p.clips.first { $0.id == right }!
    #expect(l.length == 4 && r.start == 4 && r.sourceIn == 4 && r.end == 10)
    #expect(p.split(right, at: 4.01) == nil)  // too close to an edge
    #expect(p.duration == 13)
}

@Test func pipRectKeepsAspectAndFillCovers() {
    let canvas = CGSize(width: 1080, height: 1920)
    var c = clip(1, 0, 1)
    c.fill = true
    let fill = c.rect(canvas: canvas, source: CGSize(width: 1920, height: 1080))
    #expect(fill.height == 1920 && fill.midX == 540)

    c.fill = false
    c.scale = 0.5
    c.aspect = 16.0 / 9.0
    (c.x, c.y) = c.corner(1, 1, canvas: canvas)
    let pip = c.rect(canvas: canvas, source: CGSize(width: 1920, height: 1080))
    #expect(pip.width == 540 && abs(pip.height - 303.75) < 0.01)
    #expect(abs(pip.maxX - 1080 * 0.96) < 0.5 && abs(pip.maxY - (1920 - 1080 * 0.04)) < 0.5)
}

@Test func oldProjectFilesStillOpen() throws {
    let old = #"{"clips":[],"tracks":4,"landscape":true}"#
    let p = try JSONDecoder().decode(Project.self, from: Data(old.utf8))
    #expect(p.tracks == 4 && p.landscape && p.captions.isEmpty && p.captionStyle == .rise)
}
