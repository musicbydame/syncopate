import AVFoundation
import Accelerate
import CryptoKit
import Foundation
import os

/// Local-first vocal isolation for cleaner lyric/speech transcription on dense music mixes.
/// Runs built-in vDSP Center-Channel Vocal Focus instantly with zero downloads, or uses a locally installed `demucs` CLI when present.
enum VocalIsolator {
    enum Method: String, Sendable {
        case centerFocus = "Center-Vocal Focus"
        case demucs = "Demucs AI"
    }

    enum Failure: LocalizedError {
        case noAudio, demucsFailed(String)

        var errorDescription: String? {
            switch self {
            case .noAudio: "No readable audio found to isolate vocals."
            case .demucsFailed(let msg): "Demucs separation failed: \(msg)"
            }
        }
    }

    /// Detects a locally installed `demucs` CLI in trusted Homebrew / user bin paths.
    static var demucsCLI: URL? {
        let paths = [
            "/opt/homebrew/bin/demucs",
            "/usr/local/bin/demucs",
            "\(Prefs.home)/.local/bin/demucs",
            "/usr/bin/demucs",
        ]
        return paths.map(URL.init(fileURLWithPath:)).first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Pure DSP vocal isolation: attenuates hard-panned stereo accompaniment via Mid/Side adaptive masking
    /// and applies a 180 Hz–6.5 kHz Butterworth vocal-presence band-pass filter.
    static func isolateCenterVocals(channels: [[Float]], sampleRate: Double) -> [Float] {
        guard let first = channels.first, !first.isEmpty, sampleRate > 1000 else { return [] }
        let n = first.count
        var focused: [Float]

        if channels.count >= 2, channels[1].count >= n {
            let left = channels[0]
            let right = channels[1]
            // Mid = (L + R) * 0.5, Side = (L - R) * 0.5
            var mid = [Float](repeating: 0, count: n)
            var side = [Float](repeating: 0, count: n)
            var half: Float = 0.5
            vDSP_vadd(left, 1, right, 1, &mid, 1, vDSP_Length(n))
            vDSP_vsmul(mid, 1, &half, &mid, 1, vDSP_Length(n))
            vDSP_vsub(right, 1, left, 1, &side, 1, vDSP_Length(n))
            vDSP_vsmul(side, 1, &half, &side, 1, vDSP_Length(n))

            // Smooth 20 ms envelopes for stable center-vs-side masking without zipper distortion.
            let win = max(16, Int((sampleRate * 0.020).rounded()))
            let midEnv = movingRMS(mid, window: win)
            let sideEnv = movingRMS(side, window: win)

            focused = [Float](repeating: 0, count: n)
            for i in 0..<n {
                let m = midEnv[i]
                let s = sideEnv[i]
                let ratio = m / (m + 1.6 * s + 1e-6)
                // Quadratic soft mask suppresses wide stereo instruments while keeping center vocals intact.
                let mask = ratio * ratio
                focused[i] = mid[i] * mask
            }
        } else {
            focused = first
        }

        // Apply 2nd-order Butterworth high-pass (180 Hz) and low-pass (6500 Hz) via vDSP.Biquad.
        focused = biquadFilter(focused, coefficients: highPassCoefficients(cutoff: 180, sampleRate: sampleRate))
        if sampleRate > 14_000 {
            focused = biquadFilter(focused, coefficients: lowPassCoefficients(cutoff: 6500, sampleRate: sampleRate))
        }

        // Peak-normalize to 0.90 for optimal speech recognizer SNR.
        let peak = vDSP.maximumMagnitude(focused)
        if peak > 1e-5 {
            focused = vDSP.multiply(0.90 / peak, focused)
        }
        return focused
    }

    /// Isolates vocals from `sourceURL` into a cached WAV stem aligned to `sourceURL` time 0.
    /// For normal tracks (`<= 600 s`), isolates the whole track once. For long DJ sets where `targetWindow` extends past 600 s,
    /// pads silence up to `windowStart` and isolates only the target slice so RAM stays bounded while preserving time-0 alignment.
    static func isolateToCache(from sourceURL: URL, preferDemucs: Bool = true,
                               targetWindow: (start: Double, duration: Double)? = nil,
                               maxFullSeconds: Double = 600) async throws -> (url: URL, method: Method) {
        let cacheDir = URL(fileURLWithPath: (UserDefaults.standard.string(forKey: Prefs.proxyCache) ?? Prefs.defaultProxyCache) + "/Vocals", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let attrs = try? FileManager.default.attributesOfItem(atPath: sourceURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0

        let winEnd = targetWindow.map { max(0, $0.start) + max(1, $0.duration) } ?? 0
        let needsWindowedSlice = winEnd > maxFullSeconds
        let sliceStart = needsWindowedSlice ? max(0, (targetWindow?.start ?? 0) - 4.0) : 0.0
        let sliceEnd = needsWindowedSlice ? (winEnd + 4.0) : maxFullSeconds

        func cacheURL(tag: String) -> URL {
            let spanTag = needsWindowedSlice ? "w\(Int(sliceStart))-\(Int(sliceEnd))" : "full"
            let key = "\(sourceURL.path)|\(size)|\(Int(mtime))|\(spanTag)|\(tag)"
            let hash = SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
            return cacheDir.appendingPathComponent("vocals-\(hash)-\(tag).wav")
        }

        // Only run Demucs on full tracks <= 10 min (it's slow on hour-long DJ sets) and store under its own distinct cache path.
        if preferDemucs, !needsWindowedSlice, let cli = demucsCLI {
            let demucsOut = cacheURL(tag: "demucs")
            if FileManager.default.fileExists(atPath: demucsOut.path) {
                return (demucsOut, .demucs)
            }
            do {
                try await runDemucs(cli: cli, input: sourceURL, destination: demucsOut)
                return (demucsOut, .demucs)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Fall back cleanly to vDSP under vDSP's own cache key so Demucs cache is never poisoned.
            }
        }

        let vdspOut = cacheURL(tag: "vdsp-v1")
        if FileManager.default.fileExists(atPath: vdspOut.path) {
            return (vdspOut, .centerFocus)
        }

        let rate = needsWindowedSlice ? 16_000.0 : 24_000.0
        let channels = try await AudioSyncEngine.readChannels(sourceURL, sampleRate: rate, from: sliceStart, upTo: sliceEnd)
        guard let first = channels.first, !first.isEmpty else { throw Failure.noAudio }
        try Task.checkCancellation()
        let isolated = isolateCenterVocals(channels: channels, sampleRate: rate)
        let leadingSilenceFrames = Int((sliceStart * rate).rounded())
        try writeMonoWAV(isolated, leadingSilenceFrames: leadingSilenceFrames, sampleRate: rate, to: vdspOut)
        return (vdspOut, .centerFocus)
    }

    // MARK: Private DSP & File Helpers

    private static func movingRMS(_ x: [Float], window: Int) -> [Float] {
        let n = x.count
        guard n > 0 else { return [] }
        let sq = vDSP.square(x)
        var prefix = [Double](repeating: 0, count: n + 1)
        for i in 0..<n { prefix[i + 1] = prefix[i] + Double(sq[i]) }
        let half = max(1, window / 2)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let lo = max(0, i - half)
            let hi = min(n, i + half + 1)
            let mean = (prefix[hi] - prefix[lo]) / Double(max(1, hi - lo))
            out[i] = Float(sqrt(max(0, mean)))
        }
        return out
    }

    /// 2nd-order Butterworth high-pass biquad `[b0, b1, b2, a1, a2]` normalized by `a0`.
    private static func highPassCoefficients(cutoff: Double, sampleRate: Double) -> [Double] {
        let w0 = 2.0 * .pi * cutoff / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / sqrt(2.0)
        let a0 = 1.0 + alpha
        return [
            ((1.0 + cosW) / 2.0) / a0,
            (-(1.0 + cosW)) / a0,
            ((1.0 + cosW) / 2.0) / a0,
            (-2.0 * cosW) / a0,
            (1.0 - alpha) / a0,
        ]
    }

    /// 2nd-order Butterworth low-pass biquad `[b0, b1, b2, a1, a2]` normalized by `a0`.
    private static func lowPassCoefficients(cutoff: Double, sampleRate: Double) -> [Double] {
        let w0 = 2.0 * .pi * cutoff / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / sqrt(2.0)
        let a0 = 1.0 + alpha
        return [
            ((1.0 - cosW) / 2.0) / a0,
            (1.0 - cosW) / a0,
            ((1.0 - cosW) / 2.0) / a0,
            (-2.0 * cosW) / a0,
            (1.0 - alpha) / a0,
        ]
    }

    private static func biquadFilter(_ x: [Float], coefficients: [Double]) -> [Float] {
        guard !x.isEmpty, var setup = vDSP.Biquad(coefficients: coefficients, channelCount: 1, sectionCount: 1, ofType: Float.self) else {
            return x
        }
        return setup.apply(input: x)
    }

    private static func writeMonoWAV(_ samples: [Float], leadingSilenceFrames: Int = 0, sampleRate: Double, to url: URL) throws {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent)-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let fmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        do {
            let file = try AVAudioFile(forWriting: tmp, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
            let chunkSize = 65_536
            if leadingSilenceFrames > 0 {
                let zeroBuf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(chunkSize))!
                zeroBuf.floatChannelData![0].initialize(repeating: 0, count: chunkSize)
                var rem = leadingSilenceFrames
                while rem > 0 {
                    let count = min(chunkSize, rem)
                    zeroBuf.frameLength = AVAudioFrameCount(count)
                    try file.write(from: zeroBuf)
                    rem -= count
                }
            }
            var offset = 0
            while offset < samples.count {
                let count = min(chunkSize, samples.count - offset)
                let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(count))!
                buf.frameLength = AVAudioFrameCount(count)
                samples.withUnsafeBufferPointer { ptr in
                    buf.floatChannelData![0].update(from: ptr.baseAddress! + offset, count: count)
                }
                try file.write(from: buf)
                offset += count
            }
        }
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } else {
            try FileManager.default.moveItem(at: tmp, to: url)
        }
    }

    private final class DemucsState: @unchecked Sendable {
        struct Values {
            var stderr = Data()
            var cancelled = false
            var started = false
            var finished = false
        }
        private let lock = OSAllocatedUnfairLock(initialState: Values())
        func appendStderr(_ d: Data) {
            lock.withLock {
                $0.stderr.append(d)
                // Keep tail only so long tqdm progress logs never grow unbounded.
                if $0.stderr.count > 16_384 { $0.stderr = Data($0.stderr.suffix(8_192)) }
            }
        }
        func markStarted() -> Bool {
            lock.withLock {
                if $0.cancelled { return false }
                $0.started = true
                return true
            }
        }
        func markCancelled() -> Bool {
            lock.withLock {
                $0.cancelled = true
                return $0.started && !$0.finished
            }
        }
        func finish() -> Values {
            lock.withLock {
                $0.finished = true
                return $0
            }
        }
    }

    private static func runDemucs(cli: URL, input: URL, destination: URL) async throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("syncopate-demucs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        let proc = Process()
        proc.executableURL = cli
        proc.arguments = ["--two-stems=vocals", "-o", work.path, input.path]
        var env = ProcessInfo.processInfo.environment
        let extra = "/opt/homebrew/bin:/usr/local/bin:\(Prefs.home)/.local/bin"
        env["PATH"] = extra + ":" + (env["PATH"] ?? "/usr/bin:/bin")
        proc.environment = env

        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = FileHandle.nullDevice
        let state = DemucsState()
        errPipe.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            if chunk.isEmpty { h.readabilityHandler = nil } else { state.appendStderr(chunk) }
        }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                proc.terminationHandler = { p in
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    let rem = errPipe.fileHandleForReading.readDataToEndOfFile()
                    if !rem.isEmpty { state.appendStderr(rem) }
                    let snap = state.finish()
                    if snap.cancelled {
                        cont.resume(throwing: CancellationError())
                    } else if p.terminationStatus == 0 {
                        cont.resume()
                    } else {
                        let err = String(decoding: snap.stderr, as: UTF8.self)
                        cont.resume(throwing: Failure.demucsFailed(String(err.suffix(200))))
                    }
                }
                guard state.markStarted() else {
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    proc.terminationHandler = nil
                    cont.resume(throwing: CancellationError())
                    return
                }
                do { try proc.run() } catch {
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    proc.terminationHandler = nil
                    _ = state.finish()
                    cont.resume(throwing: Failure.demucsFailed(error.localizedDescription))
                }
            }
        } onCancel: {
            if state.markCancelled(), proc.isRunning { proc.terminate() }
        }

        // Demucs outputs to `<work>/<model>/<trackname>/vocals.wav`.
        guard let vocalsURL = findVocalsWAV(in: work) else { throw Failure.demucsFailed("Demucs did not emit vocals.wav") }
        let fm = FileManager.default
        // Copy to sibling temp file first so replacement works across volumes (e.g. external SSD cache).
        let tmpDest = destination.deletingLastPathComponent().appendingPathComponent(".\(destination.lastPathComponent)-\(UUID().uuidString).wav")
        defer { try? fm.removeItem(at: tmpDest) }
        try fm.copyItem(at: vocalsURL, to: tmpDest)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: tmpDest)
        } else {
            try fm.moveItem(at: tmpDest, to: destination)
        }
    }

    private static func findVocalsWAV(in root: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return nil }
        for case let fileURL as URL in enumerator where fileURL.lastPathComponent == "vocals.wav" {
            return fileURL
        }
        return nil
    }
}
