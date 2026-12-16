import AVFoundation
import Accelerate
import Foundation
import Speech
import os

/// Local whisper.cpp (`whisper-cli`, `brew install whisper-cpp`) with DTW token timing. Fully offline once the model is on disk.
enum Transcriber {
    struct Model: Hashable, Sendable { var id: String; var title: String; var dtw: String; var size: String }
    static let models = [
        Model(id: "large-v3-turbo", title: "Turbo", dtw: "large.v3.turbo", size: "1.6 GB"),
        Model(id: "small", title: "Small", dtw: "small", size: "490 MB"),
        Model(id: "base", title: "Base", dtw: "base", size: "150 MB"),
    ]
    static func model(_ id: String?) -> Model { models.first { $0.id == id } ?? models[0] }

    enum Failure: LocalizedError {
        case noCLI, noAudio, noSpeech, lyricsMismatch, changed, whisper(String)
        var errorDescription: String? {
            switch self {
            case .lyricsMismatch: "Lyrics didn’t match. Showing heard words."
            case .changed: "Edit changed. Kept your captions."
            case .noCLI: "Whisper needs Homebrew."
            case .noAudio: "No audio to transcribe."
            case .noSpeech: "No vocals found."
            case .whisper(let s): "Whisper failed: \(s)"
            }
        }
    }

    static let modelsDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Syncopate/Models", isDirectory: true)
    static func modelURL(_ m: Model) -> URL { modelsDir.appendingPathComponent("ggml-\(m.id).bin") }
    /// Silero voice-activity model: skips the silences in a vocal stem that whisper otherwise fills with made-up lines.
    static let vadFile = "ggml-silero-v5.1.2.bin"
    static func hasModel(_ m: Model) -> Bool {
        [modelURL(m), modelsDir.appendingPathComponent(vadFile)].allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }

    static var cli: URL? {
        ["/opt/homebrew/bin/whisper-cli", "/usr/local/bin/whisper-cli"].map(URL.init(fileURLWithPath:))
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// One-time `brew install whisper-cpp`, so first Transcribe works without a trip to Terminal.
    static func installCLI() async throws {
        guard let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].map(URL.init(fileURLWithPath:))
            .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else { throw Failure.noCLI }
        try await run(brew, ["install", "whisper-cpp"]) { _ in }
        guard cli != nil else { throw Failure.noCLI }
    }

    /// One-time downloads from the whisper.cpp Hugging Face repos (the VAD model is under 1 MB).
    static func download(_ m: Model, progress: @escaping @Sendable (Double) -> Void) async throws {
        if !FileManager.default.fileExists(atPath: modelsDir.appendingPathComponent(vadFile).path) {
            try await fetch(URL(string: "https://huggingface.co/ggml-org/whisper-vad/resolve/main/\(vadFile)")!,
                            to: modelsDir.appendingPathComponent(vadFile)) { _ in }
        }
        if !FileManager.default.fileExists(atPath: modelURL(m).path) {
            try await fetch(URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-\(m.id).bin")!,
                            to: modelURL(m), progress: progress)
        }
    }

    private static func fetch(_ src: URL, to dest: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let (bytes, response) = try await URLSession.shared.bytes(from: src)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            Logger.app.error("model download \(src.lastPathComponent, privacy: .public) got HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1)")
            throw Failure.whisper("model download failed")
        }
        try FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        let part = dest.deletingLastPathComponent().appendingPathComponent(".\(dest.lastPathComponent)-\(UUID().uuidString).part")
        FileManager.default.createFile(atPath: part.path, contents: nil)
        var completed = false
        defer { if !completed { try? FileManager.default.removeItem(at: part) } }
        do {
            let h = try FileHandle(forWritingTo: part)
            defer { try? h.close() }
            let total = Double(max(response.expectedContentLength, 1))
            var buf = Data(capacity: 1 << 20), done = 0.0
            for try await b in bytes {
                try Task.checkCancellation()
                buf.append(b)
                if buf.count >= 1 << 20 {
                    try h.write(contentsOf: buf); done += Double(buf.count); buf.removeAll(keepingCapacity: true)
                    progress(min(1, done / total))
                }
            }
            if !buf.isEmpty { try h.write(contentsOf: buf) }
        }
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: part, to: dest)  // only a finished file gets the real name
        completed = true
    }

    struct Source: Equatable, Sendable {
        let url: URL
        let offset: Double
        let label: String
        let lyricsKey: String
        var stem = false
    }

    static func source(for clip: Clip) -> Source {
        let choice = clip.edit.captionSource
        if choice != .camera, let path = clip.analysis?.masterPath {
            let offset = (clip.analysis?.offset ?? 0) + clip.edit.nudge
            if choice != .music, let stem = clip.edit.vocalPath {
                return Source(url: URL(fileURLWithPath: stem), offset: offset, label: "Vocal stem", lyricsKey: path, stem: true)
            }
            return Source(url: URL(fileURLWithPath: path), offset: offset, label: "Music file", lyricsKey: path)
        }
        return Source(url: clip.url, offset: 0, label: "Camera mic", lyricsKey: clip.url.path)
    }

    /// Any 16 kHz mono audio through whisper. `vad` only for a vocal stem. Returned word times are seconds into `pcm`.
    static func transcribe(pcm: [Float], vad: Bool, model m: Model, dictionary: [String],
                           progress: @escaping @Sendable (Double) -> Void) async throws -> [CaptionWord] {
        guard let cli else { throw Failure.noCLI }
        let rate = 16000.0
        let duration = Double(pcm.count) / rate
        guard pcm.contains(where: { abs($0) > 1e-4 }) else { throw Failure.noAudio }

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("syncopate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let wav = work.appendingPathComponent("in.wav")
        try writeWAV16(pcm, rate: rate, to: wav)

        // No --prompt: on music an initial prompt made whisper invent lines in the gaps; the dictionary fixes casing after.
        var args = ["-m", modelURL(m).path, "-f", wav.path, "-l", "auto", "-ojf", "-of", work.appendingPathComponent("out").path,
                    "-sns", "-pp", "-np"]
        // VAD on a stem only: on a full mix Silero hears no voice at all (tested on real masters).
        if vad { args += ["--vad", "-vm", modelsDir.appendingPathComponent(vadFile).path] }
        // DTW word timing needs flash attention off, which on music sometimes decodes nothing; then retry without it.
        let outJSON = work.appendingPathComponent("out.json")
        var lastError: Error?
        for (passIdx, extra) in [["-nfa", "-dtw", m.dtw], []].enumerated() {
            try Task.checkCancellation()
            try? FileManager.default.removeItem(at: outJSON)
            do {
                try await run(cli, args + extra, progress: progress)
                let words = try Captions.words(fromWhisperJSON: Data(contentsOf: outJSON))
                // Anything whisper places past the clip is a repeat of an earlier line.
                let inClip = words.filter { $0.start < duration }.map { CaptionWord(text: $0.text, start: $0.start, end: min($0.end, duration)) }
                if !inClip.isEmpty { return Captions.applyDictionary(inClip, dictionary) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                if passIdx == 1 { throw error }
            }
        }
        if let lastError, !FileManager.default.fileExists(atPath: outJSON.path) { throw lastError }
        return []
    }

    /// Apple's on-device SpeechTranscriber. On music it times words where they're sung (whisper spread them over the
    /// whole clip) and returns nothing for instrumentals (whisper made up lines). Word times are clip seconds.
    /// Any 48 kHz mono audio through Apple's recognizer. Word times are seconds into `pcm`.
    @available(macOS 26, *)
    static func transcribeOnDevice(pcm: [Float], label: String, dictionary: [String],
                                   status: @escaping @Sendable (String, Double) -> Void) async throws -> [CaptionWord] {
        let rate = 48000.0  // 16 kHz through AVAssetReader made results vary run to run on sung vocals; 48 kHz is stable
        let duration = Double(pcm.count) / rate
        guard pcm.contains(where: { abs($0) > 1e-4 }) else { throw Failure.noAudio }

        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) ?? Locale(identifier: "en-US")
        let t = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
            status("Downloading Apple speech model (once)", 0)
            try await req.downloadAndInstall()
        }
        status("Listening to \(label.lowercased())…", 0)

        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("syncopate-\(UUID().uuidString).wav")
        try writeWAV16(pcm, rate: rate, to: wav)
        defer { try? FileManager.default.removeItem(at: wav) }

        let analyzer = SpeechAnalyzer(modules: [t])
        let collect = Task {
            var words: [CaptionWord] = []
            for try await r in t.results {
                guard r.isFinal else { continue }
                for run in r.text.runs {
                    guard let tr = run.audioTimeRange else { continue }
                    let rawStart = tr.start.seconds, rawEnd = tr.end.seconds
                    guard rawStart.isFinite, rawEnd.isFinite, rawStart < duration else { continue }
                    let text = String(r.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard text.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
                    let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
                    guard !parts.isEmpty else { continue }
                    let start = max(0, max(rawStart, words.last?.start ?? 0))
                    let end = max(start + 0.05, min(rawEnd, duration, start + 1.2 * Double(parts.count)))
                    // A single run can span multiple space-separated words; split so per-word styles and Lyrics.align stay accurate.
                    if parts.count > 1 {
                        words += Captions.spread(parts, from: start, to: end)
                    } else if let word = parts.first {
                        words.append(CaptionWord(text: word, start: start, end: end))
                    }
                }
                let p = duration > 0 && r.range.end.seconds.isFinite ? min(max(r.range.end.seconds / duration, 0), 1) : 0
                status("Listening to \(label.lowercased())…", p)
            }
            return words
        }
        defer { collect.cancel() }
        try await withTaskCancellationHandler {
            let file = try AVAudioFile(forReading: wav)
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } onCancel: {
            collect.cancel()
            Task { await analyzer.cancelAndFinishNow() }
        }
        let words = try await collect.value
            .filter { $0.start < duration }
            .map { CaptionWord(text: $0.text, start: $0.start, end: min($0.end, duration)) }
        return Captions.applyDictionary(words, dictionary)
    }

    /// Best available recognizer for any audio: Apple's on macOS 26+, else whisper (installed and downloaded once).
    /// `pcm(rate)` supplies mono samples at the rate the recognizer wants.
    static func auto(label: String, vad: Bool, model m: Model, dictionary: [String],
                     pcm: @Sendable (Double) async throws -> [Float],
                     status: @escaping @Sendable (String, Double) -> Void) async throws -> [CaptionWord] {
        if #available(macOS 26, *) {
            let samples = try await pcm(48000)
            let canRetry = cli != nil && hasModel(m)
            do {
                let words = try await transcribeOnDevice(pcm: samples, label: label, dictionary: dictionary, status: status)
                if !words.isEmpty || !canRetry { return words }
            } catch Failure.noAudio {
                throw Failure.noAudio
            } catch {
                guard canRetry, !Task.isCancelled, !(error is CancellationError) else { throw error }
            }
            try Task.checkCancellation()
            status("Retrying with local Whisper…", 0)
        }
        if cli == nil {
            status("Installing Whisper with Homebrew (once, a few minutes)", 0)
            try await installCLI()
        }
        if !hasModel(m) {
            status("Downloading Whisper \(m.title) (\(m.size), once)", 0)
            try await download(m) { status("Downloading Whisper \(m.title) (\(m.size), once)", $0) }
        }
        let label = "Listening to \(label.lowercased())…"
        status(label, 0)
        return try await transcribe(pcm: pcm(16000), vad: vad, model: m, dictionary: dictionary) { status(label, $0) }
    }

    /// A reel clip's span of its best source (vocal stem > synced master > camera mic). Word times are clip seconds.
    static func transcribe(_ clip: Clip, model m: Model, dictionary: [String],
                           status: @escaping @Sendable (String, Double) -> Void) async throws -> [CaptionWord] {
        guard let duration = clip.duration, duration > 0 else { throw Failure.noAudio }
        let src = source(for: clip)
        guard src.offset + duration > 0 else { throw Failure.noAudio }
        let words = try await auto(label: src.label, vad: src.stem, model: m, dictionary: dictionary, pcm: { rate in
            try await AudioSyncEngine.readMono(src.url, sampleRate: rate, from: src.offset, upTo: src.offset + duration)
        }, status: status)
        return Captions.bounded(words, to: [max(0, -src.offset)..<duration])
    }

    private static func writeWAV16(_ x: [Float], rate: Double, to url: URL) throws {
        // The mono downmix sums L+R, so a hot master peaks well above 1 and 16-bit hard-clips it into noise
        // the recognizer can't read (12% of samples on a -4 LUFS master). Scale to a 0.9 peak first.
        let peak = vDSP.maximumMagnitude(x)
        let scaled = peak > 0.9 ? vDSP.multiply(0.9 / peak, x) : x
        let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(scaled.count))!
        buf.frameLength = AVAudioFrameCount(scaled.count)
        scaled.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: scaled.count) }
        try file.write(from: buf)
    }

    /// Runs whisper-cli, reporting its `progress = N%` lines; cancelling the task kills the process.
    private static func run(_ exe: URL, _ args: [String], progress: @escaping @Sendable (Double) -> Void) async throws {
        let p = Process()
        p.executableURL = exe
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        let log = LockedLog()
        err.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            guard !data.isEmpty else { h.readabilityHandler = nil; return }
            guard let s = String(data: data, encoding: .utf8), !s.isEmpty else { return }
            log.append(s)
            if let r = s.range(of: #"progress =\s*(\d+)%"#, options: .regularExpression),
               let n = Double(s[r].filter(\.isNumber)) { progress(min(1, max(0, n / 100))) }
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                p.terminationHandler = { p in
                    err.fileHandleForReading.readabilityHandler = nil
                    if log.cancelled {
                        c.resume(throwing: CancellationError())
                    } else if p.terminationStatus == 0 {
                        c.resume()
                    } else {
                        let tail = log.text.split(separator: "\n").suffix(2).joined(separator: " ")
                        Logger.app.error("\(exe.lastPathComponent, privacy: .public) exited \(p.terminationStatus): \(tail, privacy: .public)")
                        c.resume(throwing: Failure.whisper(tail.isEmpty ? "exit \(p.terminationStatus)" : tail))
                    }
                }
                do { try p.run() } catch {
                    Logger.app.error("couldn't launch \(exe.path, privacy: .public): \(String(describing: error), privacy: .public)")
                    err.fileHandleForReading.readabilityHandler = nil
                    p.terminationHandler = nil
                    c.resume(throwing: error)
                }
            }
        } onCancel: {
            log.markCancelled()
            if p.isRunning { p.terminate() }
        }
    }

    private final class LockedLog: @unchecked Sendable {
        private let lock = NSLock()
        private var s = ""
        private var _cancelled = false
        func append(_ x: String) { lock.lock(); s += x; if s.count > 8000 { s = String(s.suffix(4000)) }; lock.unlock() }
        var text: String { lock.lock(); defer { lock.unlock() }; return s }
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
        func markCancelled() { lock.lock(); _cancelled = true; lock.unlock() }
    }
}
