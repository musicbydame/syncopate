import Foundation

/// Times are clip seconds (source video time), the same clock as `Playback.time`.
struct CaptionWord: Codable, Hashable, Sendable {
    var text: String
    var start: Double
    var end: Double
}

struct CaptionLine: Codable, Hashable, Sendable, Identifiable {
    var id = UUID()
    var words: [CaptionWord]

    var start: Double { words.first?.start ?? 0 }
    var end: Double { words.last?.end ?? 0 }
    var text: String { words.map(\.text).joined(separator: " ") }

    /// New text keeps word timings when the word count is unchanged, else spreads the words over the
    /// same span weighted by length (a long word is held longer, as it is sung).
    func retexted(_ s: String) -> CaptionLine {
        let parts = s.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !parts.isEmpty else { return self }
        var line = self
        if parts.count == words.count {
            for i in parts.indices { line.words[i].text = parts[i] }
        } else {
            line.words = Captions.spread(parts, from: start, to: end)
        }
        return line
    }

    /// Moves/stretches the line to a new span, scaling every word with it.
    func retimed(start s: Double, end e: Double) -> CaptionLine {
        let (s, e) = (max(0, s), max(max(0, s) + 0.1, e))
        let span = max(end - start, 0.001)
        var line = self
        line.words = words.map { w in
            CaptionWord(text: w.text, start: s + (w.start - start) / span * (e - s), end: s + (w.end - start) / span * (e - s))
        }
        return line
    }
}

enum CaptionStyle: String, CaseIterable, Codable, Sendable {
    case rise, light, punch, wipe, cut, focus, track, slide, marker, stack, type, editorial

    var title: String {
        switch self {
        case .rise: "Rise"
        case .light: "Light"
        case .punch: "Punch"
        case .wipe: "Wipe"
        case .cut: "Cut"
        case .focus: "Focus"
        case .track: "Track"
        case .slide: "Slide"
        case .marker: "Marker"
        case .stack: "Stack"
        case .type: "Type"
        case .editorial: "Editorial"
        }
    }

    var blurb: String {
        switch self {
        case .rise: "Each word rises out of a mask as it's sung."
        case .light: "The line waits in grey and lights up word by word."
        case .punch: "One word at a time, big and condensed."
        case .wipe: "A soft edge wipes the line on with the vocal."
        case .cut: "One word at a time on hard cuts. No easing."
        case .focus: "Words pull into focus from a soft blur."
        case .track: "Letter spacing closes in as the line lands."
        case .slide: "Words slide in from the right, one after another."
        case .marker: "A white block marks the word being sung."
        case .stack: "Words stack up the left edge, one per row."
        case .type: "Monospaced letters typed on in time."
        case .editorial: "Sentence case, a quiet fade up. Keeps punctuation."
        }
    }

    /// Display casing. Only Editorial keeps sentence case (and its punctuation).
    var uppercase: Bool { self != .editorial }
    /// Styles that show a single word at a time.
    var singleWord: Bool { self == .punch || self == .cut }
}

enum CaptionPosition: String, CaseIterable, Codable, Sendable {
    case upper, middle, lower
    var title: String { rawValue.capitalized }
    /// Line centre in 1080×1920 reference units, clear of IG and TikTok header/caption/action zones.
    var y: Double { switch self { case .upper: 430; case .middle: 900; case .lower: 1290 } }
}

enum Captions {
    static let maxChars = 18, maxWords = 4, maxGap = 0.55

    /// Words → display lines: break on a pause, end-of-phrase punctuation, or when a line gets long.
    static func group(_ words: [CaptionWord]) -> [CaptionLine] {
        var lines: [CaptionLine] = []
        var cur: [CaptionWord] = []
        for w in words {
            if let last = cur.last {
                let chars = cur.map(\.text.count).reduce(cur.count - 1, +) + 1 + w.text.count
                let phraseEnd = last.text.last.map { ".,!?;:".contains($0) } ?? false
                // whisper capitalises a new phrase even without punctuation; "I", "I'm" don't count.
                let phraseStart = w.text.first?.isUppercase == true && w.text != "I" && !w.text.hasPrefix("I'")
                // A word that closes the phrase may run one past the length limits rather than sit alone on the next line.
                let closes = w.text.last.map { ".,!?;:".contains($0) } ?? false
                let long = closes ? chars > maxChars + 8 || cur.count > maxWords : chars > maxChars || cur.count >= maxWords
                if w.start - last.end > maxGap || phraseEnd || phraseStart || long {
                    lines.append(CaptionLine(words: cur))
                    cur = []
                }
            }
            cur.append(w)
        }
        if !cur.isEmpty { lines.append(CaptionLine(words: cur)) }
        return lines
    }

    /// Words laid over [start, end] in proportion to their length.
    static func spread(_ parts: [String], from start: Double, to end: Double) -> [CaptionWord] {
        let weights = parts.map { Double(max($0.count, 2)) }
        let total = weights.reduce(0, +)
        var t = start
        return zip(parts, weights).map { p, w in
            let d = (end - start) * w / total
            defer { t += d }
            return CaptionWord(text: p, start: t, end: t + d)
        }
    }

    /// A hand-typed line at the playhead (for vocals the platforms' auto-captions miss).
    static func manual(_ text: String, at t: Double, duration: Double = 2) -> CaptionLine {
        CaptionLine(words: spread(text.split(whereSeparator: \.isWhitespace).map(String.init), from: t, to: t + duration))
    }

    /// Keeps lines in time order and stops a line from running into the next one.
    static func normalized(_ lines: [CaptionLine]) -> [CaptionLine] {
        var out = lines.filter { !$0.words.isEmpty }.sorted { $0.start < $1.start }
        for i in out.indices.dropLast() where out[i].end > out[i + 1].start {
            out[i] = out[i].retimed(start: out[i].start, end: max(out[i].start + 0.1, out[i + 1].start))
        }
        return out
    }

    /// Display form of a word: uppercase styles drop trailing punctuation, keep apostrophes.
    static func display(_ word: String, uppercase: Bool) -> String {
        guard uppercase else { return word }
        var w = Substring(word)
        while let c = w.last, ".,!?;:\"".contains(c) { w = w.dropLast() }
        while let c = w.first, "\"(".contains(c) { w = w.dropFirst() }
        return w.uppercased()
    }

    /// Producer dictionary casing: "ableton" → "Ableton", "cdj" → "CDJ".
    static func applyDictionary(_ words: [CaptionWord], _ dictionary: [String]) -> [CaptionWord] {
        let map = Dictionary(dictionary.map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        return words.map { w in
            let core = w.text.trimmingCharacters(in: .punctuationCharacters)
            guard let fixed = map[core.lowercased()], let r = w.text.range(of: core) else { return w }
            var out = w
            out.text.replaceSubrange(r, with: fixed)
            return out
        }
    }

    // MARK: whisper.cpp output

    static let hallucinations: Set<String> = [
        "thank you.", "thanks for watching!", "thank you for watching.", "gracias.", "sous-titrage st' 501",
        "you", "bye.", "music", "[music]", "(music)", "*music*", "*sad music*",
    ]

    private struct WhisperJSON: Decodable {
        struct Offsets: Decodable { var from: Double; var to: Double }
        struct Token: Decodable { var text: String; var offsets: Offsets; var t_dtw: Double? }
        struct Segment: Decodable { var offsets: Offsets; var tokens: [Token] }
        var transcription: [Segment]
    }

    /// Parses `whisper-cli -ojf -dtw …` output into words. Word starts come from the DTW token
    /// alignment when present (far tighter on sung vocals), else from the token's own timestamp.
    static func words(fromWhisperJSON data: Data, offset: Double = 0) throws -> [CaptionWord] {
        let json = try JSONDecoder().decode(WhisperJSON.self, from: data)
        var words: [CaptionWord] = []
        var lastEnd = -Double.infinity
        for seg in json.transcription {
            let segStart = seg.offsets.from / 1000, segEnd = seg.offsets.to / 1000
            let tokens = seg.tokens.filter { !$0.text.hasPrefix("[_") && !$0.text.hasPrefix("<|") }
            let text = tokens.map(\.text).joined().trimmingCharacters(in: .whitespaces).lowercased()
            // Out-of-order repeats and whisper's stock lines for silence/music are dropped.
            guard segStart >= lastEnd - 0.5, !hallucinations.contains(text), let first = tokens.first else { continue }
            lastEnd = segEnd
            // With VAD, whisper maps segment times back to the real clock but leaves token times on the
            // speech-only clock; rebasing on the segment's first token puts them back (≈0 without VAD).
            let base = segStart - first.offsets.from / 1000
            var segWords: [CaptionWord] = []
            for tok in tokens {
                let t = base + ((tok.t_dtw ?? -1) >= 0 ? tok.t_dtw! / 100 : tok.offsets.from / 1000)
                if tok.text.hasPrefix(" ") || segWords.isEmpty {
                    let text = tok.text.trimmingCharacters(in: .whitespaces)
                    guard !text.isEmpty else { continue }
                    let start = max(t, segWords.last?.start ?? words.last?.start ?? 0)
                    segWords.append(CaptionWord(text: text, start: start, end: start))
                } else {
                    segWords[segWords.count - 1].text += tok.text  // sub-word piece or punctuation
                }
            }
            // Ends: the next word's start, held at most 1.2 s so a word doesn't sit through a long gap.
            for i in segWords.indices {
                let next = i + 1 < segWords.count ? segWords[i + 1].start : segEnd
                segWords[i].end = min(max(next, segWords[i].start + 0.12), segWords[i].start + 1.2)
                segWords[i].start += offset
                segWords[i].end += offset
            }
            words += segWords.filter { $0.text.contains(where: \.isLetter) || $0.text.contains(where: \.isNumber) }
        }
        return words
    }
}
