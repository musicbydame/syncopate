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
    /// A recognizer can put a word in padding or across a cut. Merge simultaneous
    /// inputs first, then walk the ordered words and audible intervals together.
    static func bounded(_ words: [CaptionWord], to spans: [Range<Double>]) -> [CaptionWord] {
        var merged: [Range<Double>] = []
        for span in spans.sorted(by: { $0.lowerBound < $1.lowerBound }) where !span.isEmpty {
            if let last = merged.last, last.upperBound >= span.lowerBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, span.upperBound)
            } else {
                merged.append(span)
            }
        }
        var index = 0
        return words.compactMap { word in
            while index < merged.count && merged[index].upperBound <= word.start { index += 1 }
            guard index < merged.count else { return nil }
            let start = max(word.start, merged[index].lowerBound)
            let end = min(word.end, merged[index].upperBound)
            guard start < end else { return nil }
            return CaptionWord(text: word.text, start: start, end: end)
        }
    }

    static func canReplace(_ current: [CaptionLine], snapshot: [CaptionLine], with lines: [CaptionLine]) -> Bool {
        !lines.isEmpty && current == snapshot
    }

    static let maxChars = 18, maxWords = 4, maxGap = 0.55
    /// Words that lead into the next one; a length break never leaves them dangling at a line end.
    static let leadIns: Set<String> = ["a", "an", "the", "to", "of", "and", "or", "but", "in", "on", "at", "for", "with",
                                       "my", "your", "our", "their", "his", "her", "this", "that", "i", "i'm"]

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
                if w.start - last.end > maxGap || phraseEnd || phraseStart {
                    lines.append(CaptionLine(words: cur))
                    cur = []
                } else if long {
                    let carry = cur.count > 1 && leadIns.contains(last.text.lowercased()) ? [cur.removeLast()] : []
                    lines.append(CaptionLine(words: cur))
                    cur = carry
                }
            }
            cur.append(w)
        }
        if !cur.isEmpty { lines.append(CaptionLine(words: cur)) }
        return lines
    }

    /// Words laid over [start, end] in proportion to their length.
    static func spread(_ parts: [String], from start: Double, to end: Double) -> [CaptionWord] {
        guard !parts.isEmpty else { return [] }
        let span = max(end - start, 0.001)
        let weights = parts.map { Double(max($0.count, 2)) }
        let total = weights.reduce(0, +)
        var t = start
        return zip(parts, weights).map { p, w in
            let d = span * w / total
            defer { t += d }
            return CaptionWord(text: p, start: t, end: t + d)
        }
    }

    /// A hand-typed line at the playhead (for vocals the platforms' auto-captions miss).
    static func manual(_ text: String, at t: Double, duration: Double = 2) -> CaptionLine {
        CaptionLine(words: spread(text.split(whereSeparator: \.isWhitespace).map(String.init), from: t, to: t + duration))
    }

    /// The line on screen at `time` and its exit opacity (0…1), or nil when no caption should be drawn.
    /// Single-word styles (`.punch`, `.cut`) end right with their word instead of lingering 0.6 s.
    static func active(in lines: [CaptionLine], style: CaptionStyle, at time: Double) -> (line: CaptionLine, exit: Double)? {
        guard let i = lines.lastIndex(where: { !$0.words.isEmpty && $0.start <= time }) else { return nil }
        let line = lines[i]
        let nextLine = lines[(i + 1)...].first(where: { !$0.words.isEmpty })?.start ?? .infinity
        if style.singleWord {
            guard let wi = line.words.lastIndex(where: { $0.start <= time }) else { return nil }
            let word = line.words[wi]
            let nextWord = wi + 1 < line.words.count ? line.words[wi + 1].start : nextLine
            if style == .cut {
                let until = min(nextWord, word.end)
                guard time < until else { return nil }
                return (line, 1)
            }
            // `.punch`: bridge tight back-to-back words cleanly; fade out in 60 ms once the word/line ends.
            if nextWord <= word.end + 0.08 {
                guard time < nextWord else { return nil }
                return (line, 1)
            }
            let fade = 0.06
            let until = min(nextWord, word.end + fade)
            guard time < until else { return nil }
            return (line, min(1, (until - time) / fade))
        }
        let until = min(nextLine, line.end + 0.6)
        guard time < until else { return nil }
        return (line, until == nextLine ? 1 : min(1, (until - time) / 0.12))
    }

    /// Keeps lines in time order and stops a line from running into the next one.
    static func normalized(_ lines: [CaptionLine]) -> [CaptionLine] {
        var out = lines.filter { !$0.words.isEmpty }.sorted { $0.start < $1.start }
        for i in out.indices.dropFirst() {
            // Two adds at a paused playhead must not hide the earlier line.
            let previous = out[i - 1]
            let start = max(previous.start + 0.1, out[i].start)
            if start > out[i].start {
                out[i] = out[i].retimed(start: start, end: out[i].end)
            }
            if previous.end > start {
                out[i - 1] = previous.retimed(start: previous.start, end: start)
            }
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

/// Known-correct lyrics (Genius or pasted) laid onto the recognizer's timing. The recognizer gets the timing
/// right and many words wrong; aligning its words to the real lyrics keeps the timing and swaps in the real words.
enum Lyrics {
    /// Lyric text → words with their line number. `[Chorus]`-style headers and blank lines are dropped.
    static func words(_ text: String) -> [(text: String, line: Int)] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !($0.hasPrefix("[") && $0.hasSuffix("]")) }
            .enumerated()
            .flatMap { i, l in l.split(whereSeparator: \.isWhitespace).map { (String($0), i) } }
    }

    static func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// 1 for the same word, toward 0 as the edit distance grows ("flown" vs "flower" ≈ 0.67).
    static func similarity(_ a: String, _ b: String) -> Double {
        similarity(Array(a), Array(b))
    }

    private static func similarity(_ a: [Character], _ b: [Character]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return a.isEmpty && b.isEmpty ? 1 : 0 }
        if a == b { return 1 }
        let maxLen = max(a.count, b.count)
        // Quick length-difference bound: if even the length gap drops similarity below 0.5, skip Levenshtein.
        if abs(a.count - b.count) * 2 > maxLen { return 0 }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var prev = row[0]
            row[0] = i
            for j in 1...b.count {
                let cur = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
                prev = cur
            }
        }
        return 1 - Double(row[b.count]) / Double(maxLen)
    }

    /// Caption lines in the lyrics' words and line breaks, timed by the heard words; nil when too little matches.
    static func align(_ heard: [CaptionWord], to text: String) -> [CaptionLine]? {
        let lyr = words(text)
        let h = heard.map { Array(norm($0.text)) }, l = lyr.map { Array(norm($0.text)) }
        let m = h.count, n = l.count
        guard m > 0, n > 0 else { return nil }
        // Semi-global alignment: the clip is a slice of the song, so skipping lyrics before and after is free.
        let skipHeard = -1.0, skipLyric = -0.6
        // Parent matrix: 0 = diag (no match), 1 = diag (match), 2 = up (skip heard), 3 = left (skip lyric).
        var dp = Array(repeating: Array(repeating: 0.0, count: n + 1), count: m + 1)
        var back = Array(repeating: Array(repeating: UInt8(0), count: n + 1), count: m + 1)
        for i in 1...m { dp[i][0] = Double(i) * skipHeard; back[i][0] = 2 }
        for i in 1...m {
            let hi = h[i - 1]
            for j in 1...n {
                let lj = l[j - 1]
                let sim = similarity(hi, lj)
                let isMatch = sim >= (max(hi.count, lj.count) <= 4 ? 0.67 : 0.5)
                let diag = dp[i - 1][j - 1] + (isMatch ? 2 * sim : -1)
                let up = dp[i - 1][j] + skipHeard
                let left = dp[i][j - 1] + skipLyric
                if diag >= up && diag >= left {
                    dp[i][j] = diag
                    back[i][j] = isMatch ? 1 : 0
                } else if up >= left {
                    dp[i][j] = up
                    back[i][j] = 2
                } else {
                    dp[i][j] = left
                    back[i][j] = 3
                }
            }
        }
        var j = (0...n).max { dp[m][$0] < dp[m][$1] }!, i = m
        var match: [Int: Int] = [:]  // lyric index → heard index
        while i > 0, j > 0 {
            switch back[i][j] {
            case 1: match[j - 1] = i - 1; i -= 1; j -= 1
            case 0: i -= 1; j -= 1
            case 2: i -= 1
            default: j -= 1
            }
        }
        guard match.count >= max(2, m / 4), let first = match.keys.min(), let last = match.keys.max() else { return nil }

        // Vocal heard before the first solid match: recover the start of that lyric line if words precede it.
        var start = first
        var out: [CaptionWord] = []
        if let firstHeard = match[first], firstHeard > 0 {
            let from = heard[0].start, to = heard[firstHeard].start
            if to - from >= 0.1 {
                var lead = first
                while lead > 0, lyr[lead - 1].line == lyr[first].line { lead -= 1 }
                if lead < first {
                    start = lead
                    out += Captions.spread(lyr[lead..<first].map(\.text), from: from, to: to)
                }
            }
        }

        // Matched words take the heard timing; the lyric words between two matches share the time between them.
        var k = first
        while k <= last {
            let a = heard[match[k]!]
            out.append(CaptionWord(text: lyr[k].text, start: a.start, end: a.end))
            var next = k + 1
            while next <= last, match[next] == nil { next += 1 }
            if next > k + 1, next <= last {
                let run = (k + 1..<next).map { lyr[$0].text }, b = heard[match[next]!]
                if b.start - a.end >= 0.12 * Double(run.count) {
                    out += Captions.spread(run, from: a.end, to: b.start)
                } else {
                    out.removeLast()
                    out += Captions.spread([lyr[k].text] + run, from: a.start, to: max(b.start, a.end))
                }
            }
            k = next
        }

        // Vocal heard after the last solid match: finish that lyric line, then add whole lines at the pace sung so far.
        var end = last
        if let lastHeard = match[last], lastHeard < m - 1 {
            let from = heard[lastHeard].end, to = max(from + 0.1, heard[m - 1].end)
            let rate = Double(last - first + 1) / max(from - heard[match[first]!].start, 0.5)
            let budget = Int((to - from) * rate)
            while end + 1 < n, lyr[end + 1].line == lyr[last].line { end += 1 }
            while end + 1 < n {
                let len = lyr[(end + 1)...].prefix { $0.line == lyr[end + 1].line }.count
                if end - last + len > budget + len / 2 { break }
                end += len
            }
            if end > last { out += Captions.spread(lyr[(last + 1)...end].map(\.text), from: from, to: to) }
        }

        // One caption per lyric line; long lines split evenly, and a held gap inside a line breaks it too.
        var lines: [CaptionLine] = []
        var idx = 0
        for (_, group) in Dictionary(grouping: (start...end).map { lyr[$0].line }.enumerated(), by: \.element).sorted(by: { $0.key < $1.key }) {
            let ws = Array(out[idx..<idx + group.count])
            idx += group.count
            var cur: [CaptionWord] = []
            let chunks = Int(ceil(Double(ws.count) / 5)), size = Int(ceil(Double(ws.count) / Double(chunks)))
            for w in ws {
                if let prev = cur.last, cur.count >= size || w.start - prev.end > 1.0 {
                    lines.append(CaptionLine(words: cur)); cur = []
                }
                cur.append(w)
            }
            if !cur.isEmpty { lines.append(CaptionLine(words: cur)) }
        }
        return Captions.normalized(lines)
    }
}
