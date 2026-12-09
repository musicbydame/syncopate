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
