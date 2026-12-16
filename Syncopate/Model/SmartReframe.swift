import AVFoundation
import CoreGraphics
import Foundation
import Vision

/// Normalized horizontal subject center (`0` = left edge, `0.5` = center, `1` = right edge) at clip time `time`.
struct ReframeKeyframe: Codable, Hashable, Sendable {
    var time: Double
    var centerX: Double
}

/// On-device Apple Vision subject tracking for 16:9 / 4:3 → 9:16 dynamic panning.
enum SmartReframe {
    /// Samples frames across `url` and tracks faces → people → salient regions, returning smoothed horizontal pan keyframes.
    static func analyze(_ url: URL, duration: Double, sampleInterval: Double = 0.4) async -> [ReframeKeyframe] {
        guard duration.isFinite, duration > 0.2 else { return [] }
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 480, height: 480)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.15, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.15, preferredTimescale: 600)

        let step = max(0.25, sampleInterval)
        let maxSamples = 180  // cap work on long clips (~2 min at 0.67s spacing)
        let effectiveStep = max(step, duration / Double(maxSamples))
        var raw: [ReframeKeyframe] = []
        var lastX = 0.5
        var t = 0.0
        while t <= duration {
            if Task.isCancelled { return [] }
            let cm = CMTime(seconds: min(t, max(0, duration - 0.05)), preferredTimescale: 600)
            if let (cg, _) = try? await gen.image(at: cm) {
                let detected = detectSubjectX(in: cg) ?? lastX
                lastX = detected
                raw.append(ReframeKeyframe(time: t, centerX: detected))
            }
            t += effectiveStep
        }
        return smooth(raw)
    }

    /// Runs face → human → attention-saliency detection on one frame and returns normalized X in `0...1`.
    private static func detectSubjectX(in cg: CGImage) -> Double? {
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])

        let faces = VNDetectFaceRectanglesRequest()
        if (try? handler.perform([faces])) != nil, let list = faces.results, !list.isEmpty {
            // Favor largest face (DJ / speaker closest to camera).
            if let primary = list.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }) {
                return min(max(Double(primary.boundingBox.midX), 0.0), 1.0)
            }
        }

        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = true
        if (try? handler.perform([humans])) != nil, let list = humans.results, !list.isEmpty {
            if let primary = list.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }) {
                return min(max(Double(primary.boundingBox.midX), 0.0), 1.0)
            }
        }

        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        if (try? handler.perform([saliency])) != nil,
           let salient = saliency.results?.first?.salientObjects, !salient.isEmpty {
            if let primary = salient.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }) {
                return min(max(Double(primary.boundingBox.midX), 0.0), 1.0)
            }
        }
        return nil
    }

    /// Zero-phase forward-backward EMA smoothing + deadband so framing glides instead of jittering.
    static func smooth(_ raw: [ReframeKeyframe], alpha: Double = 0.28, deadband: Double = 0.03) -> [ReframeKeyframe] {
        guard raw.count > 1 else { return raw }
        let sorted = raw.sorted { $0.time < $1.time }
        let a = min(max(alpha, 0.05), 1.0)

        var fwd = sorted.map(\.centerX)
        for i in 1..<fwd.count {
            let delta = fwd[i] - fwd[i - 1]
            let target = abs(delta) < deadband ? fwd[i - 1] : fwd[i]
            fwd[i] = fwd[i - 1] + a * (target - fwd[i - 1])
        }
        var bwd = fwd
        for i in stride(from: bwd.count - 2, through: 0, by: -1) {
            bwd[i] = bwd[i + 1] + a * (fwd[i] - bwd[i + 1])
        }
        return zip(sorted, bwd).map { ReframeKeyframe(time: $0.time, centerX: min(max($1, 0), 1)) }
    }

    /// Interpolates horizontal subject center at `time` with smoothstep easing.
    static func centerX(at time: Double, keyframes: [ReframeKeyframe]) -> Double {
        guard let first = keyframes.first else { return 0.5 }
        guard keyframes.count > 1 else { return min(max(first.centerX, 0), 1) }
        if time <= first.time { return min(max(first.centerX, 0), 1) }
        guard let last = keyframes.last else { return 0.5 }
        if time >= last.time { return min(max(last.centerX, 0), 1) }

        var lo = 0, hi = keyframes.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if keyframes[mid].time <= time { lo = mid } else { hi = mid }
        }
        let a = keyframes[lo], b = keyframes[hi]
        let span = max(b.time - a.time, 1e-6)
        let u = min(max((time - a.time) / span, 0), 1)
        let smoothU = u * u * (3 - 2 * u)
        return min(max(a.centerX + (b.centerX - a.centerX) * smoothU, 0), 1)
    }

    /// Clamped horizontal translation placing `centerX` at the middle of `canvasWidth` without exposing black bars.
    static func cropTranslationX(scaledWidth: CGFloat, canvasWidth: CGFloat, centerX: Double) -> CGFloat {
        guard scaledWidth > canvasWidth else { return (canvasWidth - scaledWidth) / 2 }
        let desired = canvasWidth / 2 - scaledWidth * CGFloat(min(max(centerX, 0), 1))
        let minX = canvasWidth - scaledWidth
        return min(0, max(minX, desired))
    }
}
