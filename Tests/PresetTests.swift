import Foundation
import Testing

@Test func presetsSetCaptionsAndCanvasOnTheEditorProject() {
    let byName = Dictionary(uniqueKeysWithValues: Preset.all.map { ($0.name, $0) })
    #expect(byName.keys.sorted() == ["DJ set moment", "Studio session", "Talking head", "Track breakdown"])

    let dj = byName["DJ set moment"]!
    #expect(dj.club && dj.loudness == "-12" && dj.fx == [.zoom, .flash] && dj.captionStyle == .punch)
    let talk = byName["Talking head"]!
    #expect(!talk.club && talk.loudness == "-14" && talk.fx.isEmpty && talk.captionStyle == .editorial && talk.captionPosition == .lower)

    for preset in Preset.all {
        var p = Project()
        p.captionSize = 1.2
        p.apply(preset)
        #expect(p.captionStyle == preset.captionStyle && p.captionPosition == preset.captionPosition && p.landscape == preset.landscape)
        #expect(p.captionSize == 1.2)  // untouched
    }
}

@Test func stylePackRoundTripsAndPreservesClipSpecificEdits() throws {
    var source = ClipEdit()
    source.blend = 0.22
    source.loudness = "-12"
    source.fx = [.zoom, .flash]
    source.captionStyle = .punch
    source.captionPosition = .middle
    source.captionSize = 1.15
    source.trackID = TrackIDCard(enabled: true, artist: "Dame", title: "Midnight Pulse", label: "ID", startTime: 2.0, duration: 4.5)
    source.watermark = BrandWatermark(enabled: true, handle: "@musicbydame", corner: .bottomRight, opacity: 0.8)

    let pack = StylePack(name: "Club Signature", from: source)
    let decoded = try StylePack.decodeJSON(try pack.encodeJSON())
    #expect(decoded == pack)

    var target = ClipEdit()
    target.trimIn = 4.2
    target.trimOut = 21.5
    target.nudge = 0.03
    target.captions = [Captions.manual("Drop incoming", at: 6.0)]
    target.apply(decoded)

    // Style fields applied (with clip-specific Track ID startTime auto-cleared):
    #expect(target.blend == 0.22)
    #expect(target.loudness == "-12")
    #expect(target.fx == [.zoom, .flash])
    #expect(target.captionStyle == .punch)
    #expect(target.trackID.artist == source.trackID.artist)
    #expect(target.trackID.title == source.trackID.title)
    #expect(target.trackID.startTime == nil)
    #expect(target.watermark == source.watermark)
    // Clip-specific fields preserved:
    #expect(target.trimIn == 4.2)
    #expect(target.trimOut == 21.5)
    #expect(target.nudge == 0.03)
    #expect(target.captions.count == 1)

    // Out-of-range / NaN fields in an imported pack are safely clamped.
    var bad = decoded
    bad.blend = .nan
    bad.captionSize = 9.0
    bad.watermark.opacity = -0.5
    bad.trackID.duration = 0.01
    target.apply(bad)
    #expect(target.blend == 0)
    #expect(target.captionSize == 1.3)
    #expect(target.watermark.opacity == 0.2)
    #expect(target.trackID.duration == 0.8)
}

@Test func trackIDVisibilityAnimatesInHoldsAndFadesOut() {
    let before = TrackIDCard.visibility(at: 1.9, start: 2.0, duration: 4.0)
    #expect(before.opacity == 0)

    let entering = TrackIDCard.visibility(at: 2.1, start: 2.0, duration: 4.0)
    #expect(entering.opacity > 0 && entering.opacity < 1)
    #expect(entering.slide > 0 && entering.slide < 1)

    let mid = TrackIDCard.visibility(at: 4.0, start: 2.0, duration: 4.0)
    #expect(mid.opacity == 1 && mid.slide == 0)

    let exiting = TrackIDCard.visibility(at: 5.9, start: 2.0, duration: 4.0)
    #expect(exiting.opacity > 0 && exiting.opacity < 1)

    let after = TrackIDCard.visibility(at: 6.1, start: 2.0, duration: 4.0)
    #expect(after.opacity == 0)
}
