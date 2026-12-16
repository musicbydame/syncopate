import Foundation
import Testing

@Test func fcpxmlExportGeneratesValidXMLWithConnectedClipsMarkersAndEscaping() throws {
    var project = Project()
    project.landscape = false
    project.clips = [
        // V1 starting at 1.0 s (leaves a 1.0 s gap before it)
        TrackClip(path: "/tmp/Cam & A <Main>.mov", track: 0, start: 1.0, sourceIn: 2.0, length: 4.0, sourceDuration: 10.0, hasVideo: true),
        // V2 overlay starting at 2.0 s
        TrackClip(path: "/tmp/Overlay \"B\".mov", track: 1, start: 2.0, sourceIn: 0.5, length: 2.0, sourceDuration: 8.0, hasVideo: true),
        // Audio-only track starting at 0.0 s
        TrackClip(path: "/tmp/Master Mix.wav", track: 2, start: 0.0, sourceIn: 0.0, length: 5.0, sourceDuration: 120.0, hasVideo: false),
    ]
    project.captions = [
        Captions.manual("Bass & Kick <Drop>", at: 2.5),
    ]

    let xmlString = FCPXMLExporter.generate(project: project, name: "Club & Set <1>", fps: 30)

    // Must parse cleanly as strict XML.
    let doc = try XMLDocument(xmlString: xmlString, options: [])
    #expect(doc.rootElement()?.name == "fcpxml")
    #expect(doc.rootElement()?.attribute(forName: "version")?.stringValue == "1.10")

    // Verify format, deduplicated assets, gap, connected lanes, markers, and escaping.
    #expect(xmlString.contains(#"width="1080" height="1920""#))
    #expect(xmlString.contains(#"<gap name="Gap""#))
    #expect(xmlString.contains(#"lane="1""#))
    #expect(xmlString.contains(#"lane="-1""#))
    #expect(xmlString.contains(#"value="Bass &amp; Kick &lt;Drop&gt;""#))
    #expect(xmlString.contains(#"name="Club &amp; Set &lt;1&gt;""#))
    // Zero-duration elements must never be emitted.
    #expect(!xmlString.contains(#"duration="0/3000s""#))
}

@Test func fcpxmlDeconflictsOverlappingAudioLanesAcrossSpineItems() throws {
    var project = Project()
    project.clips = [
        TrackClip(path: "/tmp/a.mov", track: 0, start: 0.0, sourceIn: 0.0, length: 2.0, sourceDuration: 5.0, hasVideo: true),
        TrackClip(path: "/tmp/b.mov", track: 0, start: 2.0, sourceIn: 0.0, length: 2.0, sourceDuration: 5.0, hasVideo: true),
        // Continuous master audio spans both spine items (0..4 s) -> lane -1
        TrackClip(path: "/tmp/master.wav", track: 1, start: 0.0, sourceIn: 0.0, length: 4.0, sourceDuration: 10.0, hasVideo: false),
        // Second audio clip starts under spine 1 (2..3 s) while master is still active -> must get lane -2, not collide on -1!
        TrackClip(path: "/tmp/sfx.wav", track: 2, start: 2.0, sourceIn: 0.0, length: 1.0, sourceDuration: 2.0, hasVideo: false),
    ]
    let xml = FCPXMLExporter.generate(project: project, name: "MultiAudio", fps: 30)
    _ = try XMLDocument(xmlString: xml, options: [])
    #expect(xml.contains(#"lane="-1""#))
    #expect(xml.contains(#"lane="-2""#))
    #expect(!xml.contains(#"duration="0/3000s""#))
}
