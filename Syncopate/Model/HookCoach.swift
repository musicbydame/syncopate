import Foundation
import Security
import os

/// Generated Trial Reel A/B/C hooks plus a ready-to-post social caption.
struct HookCoachResult: Codable, Hashable, Sendable {
    var hooks: [String]
    var caption: String
}

enum HookCoachError: LocalizedError {
    case noLocalCLI
    case missingAPIKey(String)
    case invalidModelName
    case processFailed(String)
    case timedOut
    case apiError(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .noLocalCLI:
            "No local AI CLI found (claude, codex, gemini, or ollama). Install one or add an API key in Settings → Hook Coach."
        case .missingAPIKey(let provider):
            "Add your \(provider) API key in Settings → Hook Coach first."
        case .invalidModelName:
            "Model name cannot start with '-'."
        case .processFailed(let msg):
            "Local CLI failed: \(msg)"
        case .timedOut:
            "Local CLI timed out after 45 s. Try again or switch provider in Settings."
        case .apiError(let msg):
            "API request failed: \(msg)"
        case .invalidResponse:
            "Could not parse hooks from the model response. Try again."
        }
    }
}

/// Local-first Hook & Caption Coach: runs through an installed local CLI (`claude`, `codex`, `gemini`, `ollama`)
/// or directly against the user's own Anthropic / OpenAI API key stored in macOS Keychain. Zero Syncopate backend.
enum HookCoach {
    enum Engine: String, CaseIterable, Sendable {
        case localCLI = "local"
        case anthropic = "anthropic"
        case openai = "openai"

        var title: String {
            switch self {
            case .localCLI: "Local CLI"
            case .anthropic: "Anthropic API"
            case .openai: "OpenAI API"
            }
        }
    }

    struct Context: Sendable {
        var clipName: String
        var duration: Double
        var bpm: Double?
        var dropTime: Double?
        var transcript: String
        var trackTitle: String
        var artist: String
        var voiceRules: String
    }

    /// Builds a structured prompt grounded in the clip's musical timing and spoken transcript.
    static func buildPrompt(_ ctx: Context) -> String {
        var facts: [String] = [
            "Clip name: \(ctx.clipName)",
            String(format: "Trimmed duration: %.1f s", max(0, ctx.duration)),
        ]
        if let bpm = ctx.bpm, bpm.isFinite, bpm > 0 {
            facts.append("Tempo: \(Int(bpm.rounded())) BPM")
        }
        if let drop = ctx.dropTime, drop.isFinite, drop >= 0 {
            facts.append(String(format: "Drop hits at: %.1f s into the reel", drop))
        }
        if !ctx.trackTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let by = ctx.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            facts.append("Track: \(ctx.trackTitle)\(by.isEmpty ? "" : " by \(by)")")
        }
        let cleanTranscript = ctx.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTranscript.isEmpty {
            facts.append("Spoken / sung lines: \"\(String(cleanTranscript.prefix(600)))\"")
        }
        let rules = ctx.voiceRules.trimmingCharacters(in: .whitespacesAndNewlines)
        let styleGuide = rules.isEmpty ? Prefs.defaultVoiceRules : rules

        return """
        You are a short-form music reel copywriter for Instagram Reels and TikTok.
        Write 3 distinct opening on-screen hooks (0–3 s) for A/B Trial Reel testing, plus 1 ready-to-post caption.

        Clip context:
        \(facts.map { "- \($0)" }.joined(separator: "\n"))

        Voice & constraints:
        - \(styleGuide)
        - Each hook must be 3–8 words, concrete, and scroll-stopping without sounding like clickbait.
        - Make the 3 hooks genuinely different angles (e.g. curiosity/switch, behind-the-scenes craft, bold claim/relatable moment).
        - Caption should be 2–3 tight sentences ending with a natural send/save/comment prompt.

        Reply with ONLY valid JSON in this exact shape:
        {"hooks": ["Hook A", "Hook B", "Hook C"], "caption": "Caption text here"}
        """
    }

    /// Parses strict JSON, markdown-fenced JSON, or plain-text fallback into 1–3 hooks + caption.
    static func parseResponse(_ raw: String) throws -> HookCoachResult {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw HookCoachError.invalidResponse }

        // 1. Try decoding JSON candidates (fenced block first, then balanced `{ ... }` scan).
        if let decoded = decodeJSONCandidate(trimmed) {
            return decoded
        }

        // 2. Fallback: extract numbered/bulleted lines when a small local model ignores JSON.
        let lines = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") }
        var hooks: [String] = []
        var captionLines: [String] = []
        for line in lines {
            if let stripped = stripListPrefix(line), hooks.count < 3 {
                hooks.append(stripped)
            } else if !hooks.isEmpty {
                captionLines.append(line.replacingOccurrences(of: "Caption:", with: "", options: .caseInsensitive)
                    .trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        guard !hooks.isEmpty else { throw HookCoachError.invalidResponse }
        return HookCoachResult(hooks: hooks, caption: captionLines.filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    private static func decodeJSONCandidate(_ text: String) -> HookCoachResult? {
        func tryDecode(_ slice: Substring) -> HookCoachResult? {
            guard let data = String(slice).data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(HookCoachResult.self, from: data) else { return nil }
            let cleanHooks = decoded.hooks
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !cleanHooks.isEmpty else { return nil }
            return HookCoachResult(hooks: Array(cleanHooks.prefix(3)),
                                   caption: decoded.caption.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        // Scan every `{` with brace-depth matching (ignoring strings) so prose braces never break parsing.
        var idx = text.startIndex
        while idx < text.endIndex {
            if text[idx] == "{" {
                var depth = 0
                var inString = false
                var escaped = false
                var j = idx
                while j < text.endIndex {
                    let ch = text[j]
                    if inString {
                        if escaped { escaped = false }
                        else if ch == "\\" { escaped = true }
                        else if ch == "\"" { inString = false }
                    } else {
                        if ch == "\"" { inString = true }
                        else if ch == "{" { depth += 1 }
                        else if ch == "}" {
                            depth -= 1
                            if depth == 0 {
                                if let res = tryDecode(text[idx...j]) { return res }
                                break
                            }
                        }
                    }
                    j = text.index(after: j)
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func stripListPrefix(_ line: String) -> String? {
        let prefixes = ["1.", "2.", "3.", "1)", "2)", "3)", "- ", "• ", "* ", "Hook A:", "Hook B:", "Hook C:"]
        for p in prefixes {
            if line.lowercased().hasPrefix(p.lowercased()) {
                let rest = line.dropFirst(p.count).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'")))
                return rest.isEmpty ? nil : rest
            }
        }
        return nil
    }

    /// Discovers installed local AI CLIs in trusted Homebrew / user bin directories.
    static func detectLocalCLIs() -> [(name: String, url: URL)] {
        let home = Prefs.home
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "/usr/bin"]
        let names = ["claude", "codex", "gemini", "ollama"]
        let fm = FileManager.default
        var found: [(String, URL)] = []
        for name in names {
            for dir in dirs {
                let path = "\(dir)/\(name)"
                if fm.isExecutableFile(atPath: path) {
                    found.append((name, URL(fileURLWithPath: path)))
                    break
                }
            }
        }
        return found
    }

    /// Generates 3 hooks and a caption using the user's configured engine.
    static func generate(context: Context, engine: Engine, preferredModel: String = "") async throws -> HookCoachResult {
        let prompt = buildPrompt(context)
        let modelTrimmed = preferredModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if modelTrimmed.hasPrefix("-") { throw HookCoachError.invalidModelName }
        let raw: String
        switch engine {
        case .localCLI:
            raw = try await runLocalCLI(prompt: prompt, preferredModel: modelTrimmed)
        case .anthropic:
            guard let key = Keychain.load(account: "anthropic"), !key.isEmpty else {
                throw HookCoachError.missingAPIKey("Anthropic")
            }
            let model = modelTrimmed.isEmpty ? "claude-sonnet-4-20250514" : modelTrimmed
            raw = try await callAnthropic(prompt: prompt, apiKey: key, model: model)
        case .openai:
            guard let key = Keychain.load(account: "openai"), !key.isEmpty else {
                throw HookCoachError.missingAPIKey("OpenAI")
            }
            let model = modelTrimmed.isEmpty ? "gpt-4o-mini" : modelTrimmed
            raw = try await callOpenAI(prompt: prompt, apiKey: key, model: model)
        }
        return try parseResponse(raw)
    }

    // MARK: Backends

    private final class ProcessState: @unchecked Sendable {
        struct Values {
            var stdout = Data()
            var stderr = Data()
            var cancelled = false
            var timedOut = false
            var started = false
            var finished = false
        }
        private let lock = OSAllocatedUnfairLock(initialState: Values())

        func appendStdout(_ d: Data) { lock.withLock { if $0.stdout.count < 512_000 { $0.stdout.append(d) } } }
        func appendStderr(_ d: Data) { lock.withLock { if $0.stderr.count < 128_000 { $0.stderr.append(d) } } }
        func markStarted() -> Bool {
            lock.withLock {
                if $0.cancelled || $0.timedOut { return false }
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
        func markTimedOut() -> Bool {
            lock.withLock {
                $0.timedOut = true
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

    private static func runLocalCLI(prompt: String, preferredModel: String) async throws -> String {
        let clis = detectLocalCLIs()
        guard let picked = clis.first else { throw HookCoachError.noLocalCLI }
        let args: [String]
        switch picked.name {
        case "claude":
            args = ["-p", prompt]
        case "codex":
            args = ["exec", "--skip-git-repo-check", "--", prompt]
        case "gemini":
            args = ["-p", prompt]
        case "ollama":
            let model = preferredModel.isEmpty ? "llama3.2" : preferredModel
            args = ["run", model, prompt]
        default:
            args = [prompt]
        }

        let proc = Process()
        proc.executableURL = picked.url
        proc.arguments = args
        proc.currentDirectoryURL = FileManager.default.temporaryDirectory
        var env = ProcessInfo.processInfo.environment
        let extra = "/opt/homebrew/bin:/usr/local/bin:\(Prefs.home)/.local/bin"
        env["PATH"] = extra + ":" + (env["PATH"] ?? "/usr/bin:/bin")
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        proc.standardInput = FileHandle.nullDevice

        let state = ProcessState()
        outPipe.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            if chunk.isEmpty { h.readabilityHandler = nil } else { state.appendStdout(chunk) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            if chunk.isEmpty { h.readabilityHandler = nil } else { state.appendStderr(chunk) }
        }

        let timeoutTask = Task {
            try? await Task.sleep(for: .seconds(45))
            if !Task.isCancelled, state.markTimedOut(), proc.isRunning {
                proc.terminate()
            }
        }
        defer { timeoutTask.cancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                proc.terminationHandler = { p in
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    let remOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let remErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                    if !remOut.isEmpty { state.appendStdout(remOut) }
                    if !remErr.isEmpty { state.appendStderr(remErr) }
                    let snap = state.finish()
                    if snap.cancelled {
                        cont.resume(throwing: CancellationError())
                    } else if snap.timedOut {
                        cont.resume(throwing: HookCoachError.timedOut)
                    } else {
                        let out = String(decoding: snap.stdout, as: UTF8.self)
                        let err = String(decoding: snap.stderr, as: UTF8.self)
                        if p.terminationStatus == 0, !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            cont.resume(returning: out)
                        } else {
                            let msg = err.trimmingCharacters(in: .whitespacesAndNewlines)
                            cont.resume(throwing: HookCoachError.processFailed(msg.isEmpty ? "exit \(p.terminationStatus)" : String(msg.prefix(200))))
                        }
                    }
                }
                guard state.markStarted() else {
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    proc.terminationHandler = nil
                    cont.resume(throwing: CancellationError())
                    return
                }
                do {
                    try proc.run()
                } catch {
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    proc.terminationHandler = nil
                    _ = state.finish()
                    cont.resume(throwing: HookCoachError.processFailed(error.localizedDescription))
                }
            }
        } onCancel: {
            if state.markCancelled(), proc.isRunning {
                proc.terminate()
            }
        }
    }

    private static func callAnthropic(prompt: String, apiKey: String, model: String) async throws -> String {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 35
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 512,
            "messages": [["role": "user", "content": prompt]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = String(decoding: data.prefix(240), as: UTF8.self)
            throw HookCoachError.apiError("HTTP \(status): \(msg)")
        }
        struct AnthropicResp: Decodable {
            struct Block: Decodable { let text: String? }
            let content: [Block]
        }
        let decoded = try JSONDecoder().decode(AnthropicResp.self, from: data)
        return decoded.content.compactMap(\.text).joined(separator: "\n")
    }

    private static func callOpenAI(prompt: String, apiKey: String, model: String) async throws -> String {
        var req = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 35
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "model": model,
            "temperature": 0.8,
            "messages": [["role": "user", "content": prompt]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = String(decoding: data.prefix(240), as: UTF8.self)
            throw HookCoachError.apiError("HTTP \(status): \(msg)")
        }
        struct OpenAIResp: Decodable {
            struct Choice: Decodable {
                struct Msg: Decodable { let content: String? }
                let message: Msg
            }
            let choices: [Choice]
        }
        let decoded = try JSONDecoder().decode(OpenAIResp.self, from: data)
        return decoded.choices.first?.message.content ?? ""
    }

    // MARK: Keychain

    enum Keychain {
        private static let service = "com.syncopate.app.hookcoach"

        /// Saves a non-empty API key into macOS Keychain; never deletes an existing key if `key` is empty.
        @discardableResult
        static func save(key: String, account: String) -> Bool {
            let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, let data = clean.data(using: .utf8) else { return false }
            delete(account: account)
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked,
            ]
            return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
        }

        static func load(account: String) -> String? {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
                  let data = item as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }

        static func delete(account: String) {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
            SecItemDelete(query as CFDictionary)
        }
    }
}
