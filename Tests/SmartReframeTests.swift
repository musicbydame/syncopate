import CoreGraphics
import Testing

@Test func smartReframeSmoothsSpikesAndClampsEdges() {
    let raw = [
        ReframeKeyframe(time: 0, centerX: 0.2),
        ReframeKeyframe(time: 0.5, centerX: 0.21),
        ReframeKeyframe(time: 1.0, centerX: 0.95),  // single-frame outlier
        ReframeKeyframe(time: 1.5, centerX: 0.22),
        ReframeKeyframe(time: 2.0, centerX: 0.2),
    ]
    let smoothed = SmartReframe.smooth(raw)
    #expect(smoothed.count == raw.count)
    #expect(smoothed[2].centerX < 0.7)  // spike heavily damped

    // Interpolation stays between endpoints.
    let mid = SmartReframe.centerX(at: 0.5, keyframes: [
        ReframeKeyframe(time: 0, centerX: 0.2),
        ReframeKeyframe(time: 1, centerX: 0.8),
    ])
    #expect(abs(mid - 0.5) < 1e-6)

    // Edge clamping never exposes black bars (tx must stay within [canvasW - scaledW, 0]).
    let leftTx = SmartReframe.cropTranslationX(scaledWidth: 3413, canvasWidth: 1080, centerX: 0.0)
    let rightTx = SmartReframe.cropTranslationX(scaledWidth: 3413, canvasWidth: 1080, centerX: 1.0)
    #expect(abs(leftTx - 0) < 1e-6)
    #expect(abs(rightTx - (-2333.0)) < 1e-6)
}
