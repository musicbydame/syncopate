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

@Test func relinkFollowsTheFirstFileToSameNamedSiblings() {
    var p = Project()
    p.insert(TrackClip(path: "/old/a.mov", track: 0, start: 0, sourceIn: 0, length: 1, sourceDuration: 1))
    p.insert(TrackClip(path: "/old/b.mov", track: 0, start: 1, sourceIn: 0, length: 1, sourceDuration: 1))
    p.insert(TrackClip(path: "/old/c.mov", track: 0, start: 2, sourceIn: 0, length: 1, sourceDuration: 1))
    p.insert(TrackClip(path: "/here/d.mov", track: 0, start: 3, sourceIn: 0, length: 1, sourceDuration: 1))
    let disk: Set = ["/new/a2.mov", "/new/b.mov", "/here/d.mov", "/new/d.mov"]
    #expect(p.missingPaths(exists: disk.contains) == ["/old/a.mov", "/old/b.mov", "/old/c.mov"])
    p.relink("/old/a.mov", to: "/new/a2.mov", exists: disk.contains)
    // a: picked by hand; b: same name found beside it; c: not there, stays missing; d: never missing, untouched.
    #expect(p.clips.map(\.path) == ["/new/a2.mov", "/new/b.mov", "/old/c.mov", "/here/d.mov"])
    #expect(p.missingPaths(exists: disk.contains) == ["/old/c.mov"])
}

@Test func legacyAutosaveMovesInOnceAsUntitled() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let legacy = root.appendingPathComponent("editor-project.json"), folder = root.appendingPathComponent("Projects")
    #expect(Project.migrateLegacy(legacy, into: folder) == nil)  // nothing to migrate

    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    try Data(#"{"tracks":5}"#.utf8).write(to: legacy)
    let moved = try #require(Project.migrateLegacy(legacy, into: folder))
    #expect(moved.lastPathComponent == "Untitled.syncopate" && !fm.fileExists(atPath: legacy.path))
    #expect(try JSONDecoder().decode(Project.self, from: Data(contentsOf: moved)).tracks == 5)

    try Data("{}".utf8).write(to: legacy)  // a named project exists now: leave the old file alone
    #expect(Project.migrateLegacy(legacy, into: folder) == nil && fm.fileExists(atPath: legacy.path))
    #expect(Project.freeURL("Untitled", in: folder).lastPathComponent == "Untitled 2.syncopate")
}

@Test func captionInputsIsolateCameraOrMusicWithoutChangingEdit() {
    var project = Project()
    let camera = TrackClip(path: "mic.mov", track: 0, start: 0, sourceIn: 1, length: 3, sourceDuration: 4, volume: 0)
    let music = TrackClip(path: "live.wav", track: 0, start: 4, sourceIn: 0, length: 2, sourceDuration: 2, hasVideo: false)
    project.clips = [camera, music]
    #expect(project.captionAudio(.camera).clips.map(\.volume) == [1])
    #expect(project.captionAudio(.music).clips == [music])
    #expect(project.captionAudio(.mix).clips == [camera, music])
    #expect(project.captionAudio(.track(1)).clips.isEmpty)
    #expect(project.clips.first?.volume == 0)
}

@Test func fxClipsAutoLayerOnOverlapAndCollapseWhenRemoved() {
    var project = Project()
    let a = project.insertFX(FXClip(fx: .zoom, start: 1, end: 3))
    let b = project.insertFX(FXClip(fx: .flash, start: 2, end: 4))
    let c = project.insertFX(FXClip(fx: .shake, start: 2.5, end: 3.5))
    let d = project.insertFX(FXClip(fx: .rgb, start: 3, end: 5))  // butts against `a` on FX1
    #expect(a.track == 0 && b.track == 1 && c.track == 2 && d.track == 0)
    #expect(project.fxTrackCount == 3)

    // Removing the top layers collapses trailing empty rows automatically.
    project.fxClips.removeAll { $0.id == b.id || $0.id == c.id }
    #expect(project.fxTrackCount == 1)

    // Sync ClipEdit mirrors the exact same auto-layering behavior.
    var edit = ClipEdit()
    let s1 = edit.insertFX(FXClip(fx: .vignette, start: 0, end: 2))
    let s2 = edit.insertFX(FXClip(fx: .vhs, start: 1, end: 3))
    #expect(s1.track == 0 && s2.track == 1 && edit.fxTrackCount == 2)
}

@Test func moveGroupShiftsClipsFXAndCaptionsTogetherOrNothing() {
    var p = Project()
    p.tracks = 2
    p.insert(clip(0, 2, 2))
    p.insert(clip(0, 10, 2))  // unselected blocker
    p.fxClips = [FXClip(fx: FX.allCases[0], track: 0, start: 3, end: 4, intensity: 1, speed: 1)]
    p.captions = [Captions.manual("hi there", at: 5)]
    let (c, f, cap) = (p.clips[0].id, p.fxClips[0].id, p.captions[0].id)

    let moved = p.moveGroup(clips: [c], fx: [f], captions: [cap], by: -10, trackDelta: 1)  // clamps to earliest start
    #expect(moved)
    let m = p.clips.first { $0.id == c }!
    #expect(m.start == 0 && m.track == 1)
    #expect(p.fxClips[0].start == 1 && abs(p.captions[0].start - 3) < 1e-9)

    p.clips = p.clips.map { var x = $0; x.track = 0; return x }
    let blocked = p
    let rejected = !p.moveGroup(clips: [c], fx: [f], captions: [cap], by: 9, trackDelta: 0)  // clip would hit the blocker
    #expect(rejected && p == blocked)
}

@Test func cornerReturnsFiniteCoordinatesEvenWithZeroAspect() throws {
    var c = TrackClip(path: "/tmp/a.mov", track: 1, start: 0, sourceIn: 0, length: 2, sourceDuration: 2, fill: false)
    c.aspect = 0
    let (x, y) = c.corner(1, 1, canvas: CGSize(width: 1080, height: 1920))
    #expect(x.isFinite && y.isFinite)
    c.x = x; c.y = y
    var p = Project()
    p.insert(c)
    _ = try JSONEncoder().encode(p)
}

@Test func importSyncedPreservesTrimsAudioOffsetCaptionsAndFX() {
    var clip = Clip(url: URL(fileURLWithPath: "/tmp/clip.mov"))
    clip.duration = 20
    var analysis = ClipAnalysis()
    analysis.masterPath = "/tmp/track.wav"
    analysis.offset = 30.0
    clip.analysis = analysis
    clip.edit.trimIn = 4.0
    clip.edit.trimOut = 14.0
    clip.edit.nudge = 0.25
    clip.edit.blend = 0.15
    clip.edit.captionStyle = .punch
    clip.edit.captions = [
        CaptionLine(words: [CaptionWord(text: "EARLY", start: 1.0, end: 2.0)]),
        CaptionLine(words: [CaptionWord(text: "DROP", start: 6.0, end: 7.5)]),
    ]
    clip.edit.fxClips = [
        FXClip(fx: .zoom, track: 0, start: 5.0, end: 9.0, intensity: 0.8, speed: 1.0),
    ]

    var project = Project()
    let ids = project.importSynced(clip, duration: 20, aspect: 9.0 / 16.0, masterDuration: 180)
    #expect(ids.count == 2)
    let video = project.clips.first { $0.hasVideo }!
    let audio = project.clips.first { !$0.hasVideo }!
    #expect(video.sourceIn == 4.0 && video.length == 10.0 && abs(video.volume - 0.15) < 1e-6)
    #expect(audio.path == "/tmp/track.wav" && abs(audio.sourceIn - 34.25) < 1e-6 && abs(audio.length - 10.0) < 1e-6)
    #expect(project.captions.count == 1 && abs(project.captions[0].start - 2.0) < 1e-6 && project.captionStyle == .punch)
    #expect(project.fxClips.count == 1 && abs(project.fxClips[0].start - 1.0) < 1e-6 && abs(project.fxClips[0].end - 5.0) < 1e-6)
}

@Test func splitClearsInteriorFadesAtCutPoint() throws {
    var p = Project()
    var c = TrackClip(path: "/tmp/a.mov", track: 0, start: 0, sourceIn: 0, length: 6, sourceDuration: 6)
    c.fadeIn = 0.5
    c.fadeOut = 0.5
    p.insert(c)
    let splitID = p.split(c.id, at: 3.0)
    let rightID = try #require(splitID)
    let left = try #require(p.clips.first { $0.id == c.id })
    let right = try #require(p.clips.first { $0.id == rightID })
    #expect(left.fadeIn == 0.5 && left.fadeOut == 0)
    #expect(right.fadeIn == 0 && right.fadeOut == 0.5)
}
