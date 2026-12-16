import CoreImage
import Testing

private func avg(_ img: CIImage) -> [Float] {
    var px = [Float](repeating: 0, count: 4)
    let a = img.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: img.extent)])
    CIContext().render(a, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
    return px
}

@Test func fxKeepFrameAndHitOnTheBeat() {
    // Left half red, right half blue.
    let frame = CGRect(x: 0, y: 0, width: 108, height: 192)
    let red = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 54, height: 192))
    let img = red.composited(over: CIImage(color: .blue)).cropped(to: frame)
    let timing = FX.Timing(beats: [0, 0.5, 1, 1.5], drop: 1, fromDrop: true)

    for fx in FX.allCases { #expect(FX.render(img, t: 1.0, fx: [fx], timing: timing).extent == frame) }

    // Flash brightens on a beat after the drop, not before it.
    #expect(avg(FX.render(img, t: 1.0, fx: [.flash], timing: timing))[1] > 0.3)
    #expect(avg(FX.render(img, t: 0.5, fx: [.flash], timing: timing))[1] < 0.01)

    // Black flash: black on the beat, picture back 0.2 s later.
    #expect(avg(FX.render(img, t: 1.01, fx: [.blackFlash], timing: timing))[2] < 0.01)
    #expect(avg(FX.render(img, t: 1.2, fx: [.blackFlash], timing: timing))[2] > 0.4)

    // Shake moves the frame on the beat and is gone after its 250 ms window.
    let mid = { (i: CIImage) in avg(i.cropped(to: CGRect(x: 44, y: 0, width: 20, height: 192))) }
    #expect(mid(FX.render(img, t: 1.0, fx: [.shake], timing: timing)) != mid(img))
    #expect(mid(FX.render(img, t: 1.3, fx: [.shake], timing: timing)) == mid(img))

    // Color on drop: gray before the drop, color after.
    let before = avg(FX.render(img, t: 0.6, fx: [.colorDrop], timing: timing))
    #expect(abs(before[0] - before[2]) < 0.02 && before[1] > 0.05)
    #expect(avg(FX.render(img, t: 1.3, fx: [.colorDrop], timing: timing))[1] < 0.01)

    // Mirror flips on odd beats only (beat 3 at 1.5 s).
    let left = { (i: CIImage) in avg(i.cropped(to: CGRect(x: 0, y: 0, width: 54, height: 192)))[0] }
    #expect(left(FX.render(img, t: 1.6, fx: [.mirror], timing: timing)) < 0.1)
    #expect(left(FX.render(img, t: 1.1, fx: [.mirror], timing: timing)) > 0.9)

    // Unlinked synthetic 128 BPM fallback: Black flash still hits at t = 0 even with empty beats.
    let unlinked = FX.Timing(beats: [], drop: nil, fromDrop: false, intensity: 1.0, speed: 1.0)
    #expect(avg(FX.render(img, t: 0.01, fx: [.blackFlash], timing: unlinked))[0] < 0.05)

    // New FX keep frame extent and visibly transform pixels.
    let lookFX: [FX] = [.reboundSwing, .miniZoom, .glitch, .haloBlur, .playPendulum, .vignette]
    for fx in lookFX {
        let rendered = FX.render(img, t: 1.02, fx: [fx], timing: timing)
        #expect(rendered.extent == frame)
    }
    #expect(avg(FX.render(img, t: 1.0, fx: [.vignette], timing: timing))[0] < avg(img)[0])

    // Timed FXClip applies only inside [start, end) and round-trips drag payloads.
    let clipFX = [FXClip(fx: .blackFlash, start: 2.0, end: 3.5, intensity: 1.0, speed: 1.0)]
    let openTiming = FX.Timing(beats: [0, 1, 2, 3, 4], drop: nil, fromDrop: false)
    #expect(avg(FX.render(img, t: 1.01, clips: clipFX, timing: openTiming))[2] > 0.4)   // outside span: untouched
    #expect(avg(FX.render(img, t: 2.01, clips: clipFX, timing: openTiming))[2] < 0.01)  // inside span: black flash hits
    #expect(FX.fromDragPayload(FX.shake.dragPayload) == .shake)
    #expect(FX.stockPreviewImage.extent.width == 240)
}

@Test func fxClipsDecodeWithoutTrackAndRenderInLayerOrder() throws {
    // Legacy saved FXClip without `track` decodes cleanly to layer 0.
    let legacyJSON = #"{"id":"11111111-1111-1111-1111-111111111111","fx":"flash","start":1.0,"end":3.0,"intensity":0.8,"speed":1.0}"#
    let decoded = try JSONDecoder().decode(FXClip.self, from: Data(legacyJSON.utf8))
    #expect(decoded.track == 0 && decoded.fx == .flash && decoded.start == 1.0 && decoded.end == 3.0)

    // Higher FX track renders on top regardless of array insertion order.
    let frame = CGRect(x: 0, y: 0, width: 64, height: 64)
    let img = CIImage(color: .blue).cropped(to: frame)
    let timing = FX.Timing(beats: [0, 1, 2], drop: nil, fromDrop: false)

    let blackTop = [
        FXClip(fx: .blackFlash, track: 1, start: 0, end: 2, intensity: 1, speed: 1),
        FXClip(fx: .flash, track: 0, start: 0, end: 2, intensity: 1, speed: 1),
    ]
    let whiteTop = [
        FXClip(fx: .flash, track: 1, start: 0, end: 2, intensity: 1, speed: 1),
        FXClip(fx: .blackFlash, track: 0, start: 0, end: 2, intensity: 1, speed: 1),
    ]
    #expect(avg(FX.render(img, t: 1.01, clips: blackTop, timing: timing))[0] < 0.05)
    #expect(avg(FX.render(img, t: 1.01, clips: whiteTop, timing: timing))[0] > 0.5)
}
