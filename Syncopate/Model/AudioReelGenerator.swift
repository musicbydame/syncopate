import AVFoundation
import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO

/// Configuration for generating a 9:16 audio-only promo reel (cover art + beat-reactive visualizer + audio slice).
struct AudioReelOptions: Sendable {
    var audioURL: URL
    var coverURL: URL?
    var title: String
    var artist: String = ""
    var startTime: Double = 0
    var duration: Double = 15
    var fps: Int = 30
    var size: CGSize = CGSize(width: 1080, height: 1920)
}

enum AudioReelError: LocalizedError {
    case emptyAudio, pixelBufferFailed, writerFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyAudio: "The selected audio file has no playable audio."
        case .pixelBufferFailed: "Could not allocate a video frame buffer."
        case .writerFailed(let msg): "Promo reel render failed: \(msg)"
        }
    }
}

/// Renders a 9:16 promo reel MP4 from an audio track + optional cover art, with beat-synced cover pulse and live waveform bars.
enum AudioReelGenerator {
    /// Smooth exponential beat pulse (0...1) peaking at each beat and decaying over `decay` seconds.
    static func beatPulse(at time: Double, beats: [Double], decay: Double = 0.22) -> Double {
        guard !beats.isEmpty, decay > 0 else { return 0 }
        // Binary search for the latest beat <= time.
        var lo = 0, hi = beats.count - 1, found = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if beats[mid] <= time {
                found = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        guard found >= 0 else { return 0 }
        let dt = time - beats[found]
        guard dt >= 0, dt < decay * 5 else { return 0 }
        return exp(-dt / decay)
    }

    /// Computes `barCount` normalized visualizer bar heights (`0.08...1.0`) centered around `time`.
    static func visualizerBars(at time: Double, peaks: [Float], peaksRate: Double, barCount: Int = 32) -> [Float] {
        guard barCount > 0 else { return [] }
        guard !peaks.isEmpty, peaksRate > 0 else { return Array(repeating: 0.08, count: barCount) }
        let centerIdx = Int((time * peaksRate).rounded())
        let half = barCount / 2
        var bars = [Float](repeating: 0.08, count: barCount)
        for i in 0..<barCount {
            let offset = i - half
            let idx = min(max(centerIdx + offset, 0), peaks.count - 1)
            let raw = peaks[idx].isFinite ? max(0, min(1, peaks[idx])) : 0
            // Raised-cosine envelope tapers the outer bars while keeping the center punchy.
            let norm = barCount > 1 ? Float(i) / Float(barCount - 1) : 0.5
            let taper = 0.45 + 0.55 * sin(norm * .pi)
            let shaped = pow(raw, 0.72) * taper
            bars[i] = max(0.08, min(1.0, 0.08 + shaped * 0.92))
        }
        return bars
    }

    /// Scans the audio track to suggest the highest-energy / drop-aligned promo window.
    static func suggestBestWindow(audioURL: URL, desiredDuration: Double = 15) async throws -> (start: Double, duration: Double, bpm: Double?) {
        let asset = AVURLAsset(url: audioURL)
        let total = try await asset.load(.duration).seconds
        guard total.isFinite, total > 0.5 else { throw AudioReelError.emptyAudio }
        let dur = min(max(3, desiredDuration), total)
        let scanLen = min(total, 180.0)
        let pcm = try await AudioSyncEngine.readMono(audioURL, sampleRate: 16_000, from: 0, upTo: scanLen)
        let peaks = AudioSyncEngine.peaks(pcm, buckets: max(60, Int(scanLen * 8)))
        let grid = BeatGridAnalyzer.analyze(pcm, sampleRate: 16_000)
        let cuts = BeatGridAnalyzer.suggestCuts(duration: scanLen, grid: grid, peaks: peaks,
                                                peaksRate: Double(peaks.count) / max(scanLen, 0.1),
                                                offset: 0, nudge: 0, captions: [])
        if let best = cuts.first(where: { abs(($0.end - $0.start) - dur) < 4 }) ?? cuts.first {
            let start = max(0, min(total - dur, best.start))
            return (start, dur, grid?.bpm)
        }
        return (max(0, (total - dur) * 0.35), dur, grid?.bpm)
    }

    /// Renders the promo reel atomically to `outputURL` and returns `outputURL`.
    static func generate(_ options: AudioReelOptions, to outputURL: URL,
                         progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let asset = AVURLAsset(url: options.audioURL)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let srcTrack = audioTracks.first else { throw AudioReelError.emptyAudio }
        let trackRange = try await srcTrack.load(.timeRange)
        let trackStart = trackRange.start.seconds.isFinite ? max(0, trackRange.start.seconds) : 0
        let trackEnd = trackRange.end.seconds.isFinite ? trackRange.end.seconds : (try await asset.load(.duration).seconds)
        let availableDuration = trackEnd - trackStart
        guard availableDuration.isFinite, availableDuration > 0.2 else {
            throw AudioReelError.emptyAudio
        }

        let start = max(trackStart, min(options.startTime, max(trackStart, trackEnd - 0.2)))
        let dur = max(0.2, min(options.duration, trackEnd - start))
        let fps = max(24, min(60, options.fps))
        let width = Int(options.size.width)
        let height = Int(options.size.height)

        // 1. Analyze the audio slice for visualizer peaks & beat pulse.
        let analysisRate = 16_000.0
        let pcm = try await AudioSyncEngine.readMono(options.audioURL, sampleRate: analysisRate, from: start, upTo: start + dur)
        let buckets = max(32, Int((dur * Double(fps)).rounded()))
        let rawPeaks = AudioSyncEngine.peaks(pcm, buckets: buckets)
        let maxPeak = max(0.15, rawPeaks.max() ?? 1.0)
        let peaks = rawPeaks.map { min(1.0, $0 / maxPeak) }
        let peaksRate = Double(peaks.count) / max(dur, 0.001)
        let grid = BeatGridAnalyzer.analyze(pcm, sampleRate: analysisRate)
        let beats = grid?.beats ?? []

        // 2. Pre-render static backdrop and cover art once for fast per-frame compositing.
        let coverCG = options.coverURL.flatMap { loadCGImage(from: $0) }
        let backdrop = makeBackdrop(cover: coverCG, width: width, height: height)
        let coverCard = coverCG.flatMap { makeSquareCover($0, side: Int(Double(width) * 0.68)) }

        // 3. Prepare atomic temp MP4 writer.
        let dir = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(".\(outputURL.deletingPathExtension().lastPathComponent)-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let writer = try AVAssetWriter(outputURL: tmp, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 14_000_000,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: fps * 2,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        writer.add(videoInput)

        // Audio reader & writer input for the trimmed audio slice with clean fade-in/out.
        let audioComp = AVMutableComposition()
        let compAudio = audioComp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
        let rawSlice = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 48000),
                                   duration: CMTime(seconds: dur, preferredTimescale: 48000))
        let sliceRange = rawSlice.intersection(trackRange)
        guard sliceRange.duration.seconds > 0.05 else { throw AudioReelError.emptyAudio }
        try withExtendedLifetime(asset) {
            try compAudio.insertTimeRange(sliceRange, of: srcTrack, at: .zero)
        }

        let audioMix = AVMutableAudioMix()
        let mixParams = AVMutableAudioMixInputParameters(track: compAudio)
        let fadeIn = min(0.03, dur * 0.1)
        let fadeOut = min(0.25, dur * 0.2)
        mixParams.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1,
                                timeRange: CMTimeRange(start: .zero, duration: CMTime(seconds: fadeIn, preferredTimescale: 48000)))
        mixParams.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0,
                                timeRange: CMTimeRange(start: CMTime(seconds: max(fadeIn, dur - fadeOut), preferredTimescale: 48000),
                                                       duration: CMTime(seconds: fadeOut, preferredTimescale: 48000)))
        audioMix.inputParameters = [mixParams]

        let reader = try AVAssetReader(asset: audioComp)
        let audioOutput = AVAssetReaderAudioMixOutput(audioTracks: [compAudio], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        audioOutput.audioMix = audioMix
        reader.add(audioOutput)

        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 320_000,
        ])
        audioInput.expectsMediaDataInRealTime = false
        writer.add(audioInput)

        guard reader.startReading(), writer.startWriting() else {
            throw AudioReelError.writerFailed(writer.error?.localizedDescription ?? reader.error?.localizedDescription ?? "Could not start")
        }
        writer.startSession(atSourceTime: .zero)

        let totalFrames = max(1, Int((dur * Double(fps)).rounded()))
        let cleanTitle = options.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = options.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        // Pump video and audio concurrently via structured tasks; cancel reader & writer cleanly on error/cancellation.
        nonisolated(unsafe) let vIn = videoInput
        nonisolated(unsafe) let vAd = adaptor
        nonisolated(unsafe) let aOut = audioOutput
        nonisolated(unsafe) let aIn = audioInput
        nonisolated(unsafe) let wRef = writer
        nonisolated(unsafe) let rRef = reader

        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    for frame in 0..<totalFrames {
                        try Task.checkCancellation()
                        while !vIn.isReadyForMoreMediaData {
                            if wRef.status != .writing {
                                throw AudioReelError.writerFailed(wRef.error?.localizedDescription ?? "Video encoder stopped")
                            }
                            try Task.checkCancellation()
                            try await Task.sleep(for: .milliseconds(2))
                        }
                        let t = Double(frame) / Double(fps)
                        let pulse = Self.beatPulse(at: t, beats: beats)
                        let bars = Self.visualizerBars(at: t, peaks: peaks, peaksRate: peaksRate, barCount: 32)
                        guard let pool = vAd.pixelBufferPool else { throw AudioReelError.pixelBufferFailed }
                        var pb: CVPixelBuffer?
                        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess, let buffer = pb else {
                            throw AudioReelError.pixelBufferFailed
                        }
                        Self.drawFrame(into: buffer, width: width, height: height, colorSpace: colorSpace,
                                       backdrop: backdrop, coverCard: coverCard,
                                       title: cleanTitle, artist: cleanArtist,
                                       pulse: pulse, bars: bars)
                        let pts = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
                        guard vAd.append(buffer, withPresentationTime: pts) else {
                            throw AudioReelError.writerFailed(wRef.error?.localizedDescription ?? "Failed appending video frame")
                        }
                        if frame % 3 == 0 || frame == totalFrames - 1 {
                            progress(Double(frame + 1) / Double(totalFrames))
                        }
                    }
                    vIn.markAsFinished()
                }

                group.addTask {
                    while true {
                        try Task.checkCancellation()
                        if !aIn.isReadyForMoreMediaData {
                            if wRef.status != .writing {
                                throw AudioReelError.writerFailed(wRef.error?.localizedDescription ?? "Audio encoder stopped")
                            }
                            try await Task.sleep(for: .milliseconds(2))
                            continue
                        }
                        guard let sb = aOut.copyNextSampleBuffer() else { break }
                        guard aIn.append(sb) else {
                            throw AudioReelError.writerFailed(wRef.error?.localizedDescription ?? "Failed appending audio buffer")
                        }
                    }
                    aIn.markAsFinished()
                }

                try await group.waitForAll()
            }
        } catch {
            rRef.cancelReading()
            wRef.cancelWriting()
            throw error
        }

        await writer.finishWriting()
        guard writer.status == .completed else {
            throw AudioReelError.writerFailed(writer.error?.localizedDescription ?? "Unknown writer error")
        }

        if FileManager.default.fileExists(atPath: outputURL.path) {
            _ = try FileManager.default.replaceItemAt(outputURL, withItemAt: tmp)
        } else {
            try FileManager.default.moveItem(at: tmp, to: outputURL)
        }
        return outputURL
    }

    // MARK: Rendering Helpers

    private static func loadCGImage(from url: URL) -> CGImage? {
        // Apply EXIF orientation so portrait/rotated phone photos render upright.
        if let ci = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) {
            return CIContext().createCGImage(ci, from: ci.extent)
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private static func makeBackdrop(cover: CGImage?, width: Int, height: Int) -> CGImage? {
        let size = CGSize(width: width, height: height)
        if let cover {
            let ci = CIImage(cgImage: cover)
            let scale = max(size.width / max(ci.extent.width, 1), size.height / max(ci.extent.height, 1)) * 1.15
            let scaled = ci
                .transformed(by: CGAffineTransform(translationX: -ci.extent.minX, y: -ci.extent.minY))
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .transformed(by: CGAffineTransform(translationX: (size.width - ci.extent.width * scale) / 2,
                                                   y: (size.height - ci.extent.height * scale) / 2))
                .clampedToExtent()
                .applyingGaussianBlur(sigma: 42)
                .cropped(to: CGRect(origin: .zero, size: size))
            let darken = CIImage(color: CIColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 0.62)).cropped(to: CGRect(origin: .zero, size: size))
            let comp = darken.composited(over: scaled)
            return CIContext().createCGImage(comp, from: CGRect(origin: .zero, size: size))
        }
        // Fallback dark studio gradient.
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        let colors = [CGColor(red: 0.14, green: 0.09, blue: 0.10, alpha: 1),
                      CGColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1)] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 1]) {
            ctx.drawRadialGradient(grad,
                                   startCenter: CGPoint(x: size.width * 0.5, y: size.height * 0.58), startRadius: 20,
                                   endCenter: CGPoint(x: size.width * 0.5, y: size.height * 0.5), endRadius: size.height * 0.65,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        return ctx.makeImage()
    }

    private static func makeSquareCover(_ cover: CGImage, side: Int) -> CGImage? {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        ctx.interpolationQuality = .high
        let s = CGFloat(side)
        let w = CGFloat(cover.width), h = CGFloat(cover.height)
        let scale = max(s / max(w, 1), s / max(h, 1))
        let dw = w * scale, dh = h * scale
        ctx.draw(cover, in: CGRect(x: (s - dw) / 2, y: (s - dh) / 2, width: dw, height: dh))
        return ctx.makeImage()
    }

    private static func drawFrame(into buffer: CVPixelBuffer, width: Int, height: Int, colorSpace: CGColorSpace,
                                  backdrop: CGImage?, coverCard: CGImage?,
                                  title: String, artist: String,
                                  pulse: Double, bars: [Float]) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let bpr = CVPixelBufferGetBytesPerRow(buffer)
        guard let ctx = CGContext(
            data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bpr,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return }

        let w = CGFloat(width), h = CGFloat(height)
        let scaleFactor = w / 1080.0

        // 1. Backdrop
        if let backdrop {
            ctx.draw(backdrop, in: CGRect(x: 0, y: 0, width: w, height: h))
        } else {
            ctx.setFillColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }

        // 2. Beat-reactive cover card (CG coordinates: origin at bottom-left; safe center around y = 0.56 * h).
        let cardSide = w * 0.68 * CGFloat(1.0 + 0.042 * pulse)
        let cardRect = CGRect(x: (w - cardSide) / 2, y: h * 0.57 - cardSide / 2, width: cardSide, height: cardSide)
        let radius = 26 * scaleFactor
        let cardPath = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -18 * scaleFactor),
                      blur: (36 + CGFloat(pulse) * 24) * scaleFactor,
                      color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.58))
        ctx.addPath(cardPath)
        ctx.setFillColor(red: 0.11, green: 0.11, blue: 0.13, alpha: 1)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.clip()
        if let coverCard {
            ctx.draw(coverCard, in: cardRect)
        } else {
            // Minimal geometric vinyl mark when no cover art is supplied.
            ctx.setFillColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1)
            ctx.fill(cardRect)
            let center = CGPoint(x: cardRect.midX, y: cardRect.midY)
            for ring in [0.38, 0.28, 0.18] as [CGFloat] {
                ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.12)
                ctx.setLineWidth(2 * scaleFactor)
                ctx.addArc(center: center, radius: cardSide * ring, startAngle: 0, endAngle: .pi * 2, clockwise: false)
                ctx.strokePath()
            }
            ctx.setFillColor(red: 0.91, green: 0.39, blue: 0.29, alpha: 0.92)
            ctx.addArc(center: center, radius: cardSide * 0.085, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.fillPath()
        }
        ctx.restoreGState()

        ctx.addPath(cardPath)
        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.18 + CGFloat(pulse) * 0.16)
        ctx.setLineWidth(2 * scaleFactor)
        ctx.strokePath()

        // 3. Title & Artist text anchored to unpulsed cover bottom so typography never bounces on beats.
        let baseCardSide = w * 0.68
        let textTopY = (h * 0.57 - baseCardSide / 2) - 58 * scaleFactor
        if !title.isEmpty {
            drawCenteredText(title, in: ctx, y: textTopY, width: w * 0.84, canvasWidth: w,
                             fontSize: 48 * scaleFactor, weight: .bold, alpha: 0.98)
        }
        if !artist.isEmpty {
            drawCenteredText(artist, in: ctx, y: textTopY - 54 * scaleFactor, width: w * 0.84, canvasWidth: w,
                             fontSize: 32 * scaleFactor, weight: .medium, alpha: 0.72)
        }

        // 4. 32-bar beat-reactive symmetric capsule visualizer above the bottom safe zone (y ≈ 0.25 * h).
        let barZoneW = w * 0.74
        let barZoneX = (w - barZoneW) / 2
        let barCenterY = h * 0.265
        let maxBarH = 148 * scaleFactor
        let count = max(1, bars.count)
        let pitch = barZoneW / CGFloat(count)
        let barW = max(4 * scaleFactor, pitch * 0.56)

        for (i, level) in bars.enumerated() {
            let bh = max(barW, CGFloat(level) * maxBarH * CGFloat(1.0 + 0.18 * pulse))
            let bx = barZoneX + CGFloat(i) * pitch + (pitch - barW) / 2
            let by = barCenterY - bh / 2
            let rect = CGRect(x: bx, y: by, width: barW, height: bh)
            let p = CGPath(roundedRect: rect, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil)
            // Accent coral tint on louder peaks, crisp white on mid-levels.
            let hot = CGFloat(max(0, min(1, (level - 0.55) / 0.45)))
            ctx.setFillColor(red: 1.0 - hot * 0.09, green: 1.0 - hot * 0.61, blue: 1.0 - hot * 0.71, alpha: 0.45 + CGFloat(level) * 0.52)
            ctx.addPath(p)
            ctx.fillPath()
        }
    }

    private enum TextWeight { case bold, medium }

    private static func drawCenteredText(_ text: String, in ctx: CGContext, y: CGFloat, width: CGFloat, canvasWidth: CGFloat,
                                         fontSize: CGFloat, weight: TextWeight, alpha: CGFloat) {
        let name: CFString = (weight == .bold ? "HelveticaNeue-Bold" : "HelveticaNeue-Medium") as CFString
        let font = CTFontCreateWithName(name, fontSize, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: CGColor(red: 1, green: 1, blue: 1, alpha: alpha),
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        let bounds = CTLineGetBoundsWithOptions(line, [])
        let drawW = min(bounds.width, width)
        let scale = bounds.width > width && bounds.width > 0 ? width / bounds.width : 1.0

        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: (canvasWidth - drawW) / 2, y: y)
        if scale < 1.0 { ctx.scaleBy(x: scale, y: scale) }
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}
