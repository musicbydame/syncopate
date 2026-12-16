import AVFoundation
import CoreImage
import Foundation
import os

/// Render settings shared by both windows' Export. Stored in UserDefaults so the last choice sticks.
struct ExportSettings: Codable, Hashable, Sendable {
    enum Platform: String, Codable, CaseIterable, Sendable {
        case reels = "IG Reels", tiktok = "TikTok", shorts = "YT Shorts", feed4x5 = "4:5 Feed", custom = "Custom"
    }
    enum Codec: String, Codable, CaseIterable, Sendable {
        case h264 = "H.264", hevc = "HEVC", prores = "ProRes 422"
    }
    enum Quality: String, Codable, CaseIterable, Sendable { case social = "Social", high = "High", max = "Max" }

    var platform = Platform.reels
    /// Short side in pixels: 720, 1080, 1440 or 2160.
    var resolution = 1080
    /// 0 = Match source frame rate; otherwise 24, 25, 30, 50, or 60.
    var fps = 0
    var codec = Codec.h264
    var quality = Quality.high

    static let resolutions = [(720, "720p"), (1080, "1080p"), (1440, "1440p"), (2160, "4K")]
    static let rates = [0, 24, 25, 30, 50, 60]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platform = (try? c.decodeIfPresent(Platform.self, forKey: .platform)) ?? .reels
        resolution = (try? c.decodeIfPresent(Int.self, forKey: .resolution)) ?? 1080
        fps = (try? c.decodeIfPresent(Int.self, forKey: .fps)) ?? 30
        codec = (try? c.decodeIfPresent(Codec.self, forKey: .codec)) ?? .h264
        quality = (try? c.decodeIfPresent(Quality.self, forKey: .quality)) ?? .high
    }

    mutating func apply(_ p: Platform) {
        platform = p
        switch p {
        case .reels: resolution = 1080; fps = 0; codec = .h264; quality = .high
        case .tiktok: resolution = 1080; fps = 0; codec = .h264; quality = .high
        case .shorts: resolution = 1080; fps = 60; codec = .h264; quality = .high
        case .feed4x5: resolution = 1080; fps = 0; codec = .h264; quality = .high
        case .custom: break
        }
    }

    func resolvedFPS(source: Double? = nil) -> Int {
        if fps > 0 { return fps }
        guard let source, source.isFinite, source > 1 else { return 30 }
        return min(60, max(24, Int(source.rounded())))
    }

    func withResolvedFPS(source: Double?) -> ExportSettings {
        var copy = self
        copy.fps = resolvedFPS(source: source)
        return copy
    }

    private static let key = "exportSettings"
    static var saved: ExportSettings {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? .init() }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    func size(landscape: Bool) -> CGSize {
        let short = Double(resolution)
        if !landscape && platform == .feed4x5 {
            let h = floor((short * 5 / 4) / 2) * 2
            return CGSize(width: short, height: h)
        }
        let long = floor((short * 16 / 9) / 2) * 2
        return landscape ? CGSize(width: long, height: short) : CGSize(width: short, height: long)
    }

    /// Video bits per second: 1080p30 H.264 at 10 / 20 / 40 Mbps, scaled by pixels and frame rate. Nil for ProRes.
    var bitrate: Int? {
        guard codec != .prores else { return nil }
        let base: Double = switch quality { case .social: 10e6; case .high: 20e6; case .max: 40e6 }
        let pixels = Double(resolution * resolution) / (1080 * 1080)
        let motion = resolvedFPS() > 30 ? 1.5 : 1
        return Int(base * pixels * motion * (codec == .hevc ? 0.65 : 1))
    }

    var fileType: AVFileType { codec == .prores ? .mov : .mp4 }
    var fileExtension: String { codec == .prores ? "mov" : "mp4" }

    /// Rough output size for the options sheet (ProRes 422 ≈ 147 Mbps at 1080p30).
    func estimatedBytes(duration: Double) -> Double {
        let effFPS = resolvedFPS()
        let video = Double(bitrate ?? Int(147e6 * Double(resolution * resolution) / (1080 * 1080) * Double(effFPS) / 30))
        return (video + 320_000) * duration / 8
    }
}

/// Reader → writer render, so bitrate, codec and frame rate are real choices (AVAssetExportSession only has presets).
enum Exporter {
    /// Returns a non-clobbering export URL inside `folder` ("Base.mp4", "Base 2.mp4", ...).
    static func freeURL(in folder: URL, base: String, ext: String) -> URL {
        let clean = base.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = clean.isEmpty ? "Export" : clean
        var candidate = folder.appendingPathComponent("\(stem).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(stem) \(n).\(ext)")
            n += 1
        }
        return candidate
    }

    /// Immutable render inputs transferred across isolation boundaries after composition build.
    struct Inputs: @unchecked Sendable {
        let asset: AVAsset
        let video: AVVideoComposition
        let audio: AVAudioMix?
    }

    static func render(_ inputs: Inputs, timeRange: CMTimeRange,
                       settings: ExportSettings, to url: URL, overlay: (@MainActor @Sendable (Double) -> CGImage?)? = nil,
                       progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = inputs.asset
        let video = inputs.video
        let audio = inputs.audio
        // Render into a sibling temp file first so cancellation or failure never destroys an existing export.
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(".\(url.deletingPathExtension().lastPathComponent)-\(UUID().uuidString).\(settings.fileExtension)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = timeRange
        let writer = try AVAssetWriter(outputURL: tmp, fileType: settings.fileType)
        writer.shouldOptimizeForNetworkUse = true  // moov atom first, so uploads can start playing right away
        let size = video.renderSize

        var pumps: [(AVAssetReaderOutput, AVAssetWriterInput, Bool)] = []
        var adaptor: AVAssetWriterInputPixelBufferAdaptor?
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        if !videoTracks.isEmpty {
            let out = AVAssetReaderVideoCompositionOutput(videoTracks: videoTracks,
                                                          videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            out.videoComposition = video
            let effFPS = settings.resolvedFPS()
            var props: [String: Any] = [AVVideoExpectedSourceFrameRateKey: effFPS, AVVideoMaxKeyFrameIntervalKey: effFPS * 2]
            if let bps = settings.bitrate { props[AVVideoAverageBitRateKey] = bps }
            if settings.codec == .h264 { props[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
            let codec: AVVideoCodecType = switch settings.codec { case .h264: .h264; case .hevc: .hevc; case .prores: .proRes422 }
            var out_: [String: Any] = [
                AVVideoCodecKey: codec,
                AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            ]
            if settings.codec != .prores {
                out_[AVVideoCompressionPropertiesKey] = props
                out_[AVVideoColorPropertiesKey] = [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ]
            }
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: out_)
            input.expectsMediaDataInRealTime = false
            pumps.append((out, input, overlay != nil))
            if overlay != nil {
                adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
                ])
            }
        }
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        if !audioTracks.isEmpty {
            let out = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
            ])
            out.audioMix = audio
            // ProRes masters keep uncompressed audio; uploads get 320 kbps AAC.
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings.codec == .prores
                ? [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
                   AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false]
                : [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 320_000])
            input.expectsMediaDataInRealTime = false
            pumps.append((out, input, false))
        }
        for (out, input, _) in pumps {
            out.alwaysCopiesSampleData = false
            guard reader.canAdd(out), writer.canAdd(input) else { throw CocoaError(.featureUnsupported) }
            reader.add(out)
            writer.add(input)
        }
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: timeRange.start)

        let job = Job()
        nonisolated(unsafe) let adaptorRef = adaptor
        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for (i, (out, input, usesOverlay)) in pumps.enumerated() {
                    nonisolated(unsafe) let (out, input) = (out, input)
                    if usesOverlay, let overlay, let stamp = adaptorRef {
                        nonisolated(unsafe) let stamp = stamp
                        group.addTask {
                            // No color management: frames go out exactly as the compositor made them.
                            let ci = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
                            var lastReported = -1.0
                            while !job.cancelled {
                                while !job.cancelled && !input.isReadyForMoreMediaData {
                                    try? await Task.sleep(for: .milliseconds(2))
                                }
                                if job.cancelled { break }
                                guard let buf = out.copyNextSampleBuffer() else { break }
                                if i == 0, input.mediaType == .video, timeRange.duration.seconds > 0 {
                                    let p = min(1, max(0, (buf.presentationTimeStamp - timeRange.start).seconds / timeRange.duration.seconds))
                                    if p - lastReported >= 0.005 || p >= 0.999 {
                                        lastReported = p
                                        progress(p)
                                    }
                                }
                                let t = buf.presentationTimeStamp
                                let top = await MainActor.run { overlay(t.seconds) }
                                if job.cancelled { break }
                                let ok: Bool
                                if let top, let src = buf.imageBuffer, let pool = stamp.pixelBufferPool {
                                    var dst: CVPixelBuffer?
                                    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &dst)
                                    if let dst {
                                        let base = CIImage(cvPixelBuffer: src)
                                        ci.render(CIImage(cgImage: top).composited(over: base), to: dst)
                                        ok = stamp.append(dst, withPresentationTime: t)
                                    } else { ok = false }
                                } else {
                                    // No active caption on this frame: append original sample buffer with zero extra copy.
                                    ok = input.append(buf)
                                }
                                if !ok {
                                    job.cancel()
                                    break
                                }
                            }
                            input.markAsFinished()
                        }
                    } else {
                        group.addTask {
                            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                                let gate = Once()
                                let prog = ProgressThrottle()
                                input.requestMediaDataWhenReady(on: DispatchQueue(label: "syncopate.export.\(i)")) {
                                    while !gate.done, input.isReadyForMoreMediaData {
                                        guard !job.cancelled, let buf = out.copyNextSampleBuffer() else {
                                            if gate.finish() { input.markAsFinished(); c.resume() }
                                            return
                                        }
                                        if i == 0, input.mediaType == .video, timeRange.duration.seconds > 0 {
                                            let p = min(1, max(0, (buf.presentationTimeStamp - timeRange.start).seconds / timeRange.duration.seconds))
                                            if prog.shouldReport(p) { progress(p) }
                                        }
                                        if !input.append(buf) {
                                            job.cancel()
                                            if gate.finish() { input.markAsFinished(); c.resume() }
                                            return
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                try await group.waitForAll()
            }
        } onCancel: { job.cancel() }

        // All pump tasks have stopped touching `reader`, so calling `cancelReading()` here is thread-safe.
        if job.cancelled || reader.status == .failed || writer.status == .failed {
            reader.cancelReading()
            let error = writer.error ?? reader.error ?? CancellationError()
            if !(error is CancellationError) { Logger.app.error("export failed: \(String(describing: error), privacy: .public)") }
            writer.cancelWriting()
            throw error
        }
        await writer.finishWriting()
        if let error = writer.error { throw error }
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } else {
            try FileManager.default.moveItem(at: tmp, to: url)
        }
    }

    private final class Job: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
        func cancel() { lock.lock(); stopped = true; lock.unlock() }
    }

    private final class ProgressThrottle: @unchecked Sendable {
        private let lock = NSLock()
        private var last = -1.0
        func shouldReport(_ p: Double) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard p - last >= 0.005 || p >= 0.999 else { return false }
            last = p
            return true
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false
        var done: Bool { lock.lock(); defer { lock.unlock() }; return fired }
        func finish() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if fired { return false }
            fired = true
            return true
        }
    }
}
