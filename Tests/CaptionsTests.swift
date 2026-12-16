import Foundation
import Testing

private func w(_ t: String, _ s: Double, _ e: Double) -> CaptionWord { CaptionWord(text: t, start: s, end: e) }

@Test func groupsOnPausePunctuationAndLength() {
    let lines = Captions.group([
        w("turn", 0, 0.3), w("it", 0.3, 0.5), w("up,", 0.5, 0.8),          // comma ends the phrase
        w("I", 0.82, 0.88),                                                  // "I" is no phrase start
        w("we", 0.9, 1.0), w("move", 1.0, 1.3),
        w("tonight", 2.5, 3.0),                                            // 1.2 s pause
        w("everybody", 3.0, 3.4), w("somebody", 3.4, 3.8), w("x", 3.8, 4), // > 18 chars
    ])
    #expect(lines.map(\.text) == ["turn it up,", "I we move", "tonight everybody", "somebody x"])
    #expect(Captions.group([w("taste", 0, 0.2), w("it", 0.2, 0.4), w("Got", 0.4, 0.6)]).map(\.text) == ["taste it", "Got"])
}

@Test func retextKeepsTimingWhenWordCountMatches() {
    let line = CaptionLine(words: [w("helo", 1, 1.4), w("wrld", 1.4, 2)])
    let fixed = line.retexted("hello world")
    #expect(fixed.words == [w("hello", 1, 1.4), w("world", 1.4, 2)])
    let more = line.retexted("hello big world")
    #expect(more.words.count == 3 && more.start == 1 && abs(more.end - 2) < 1e-9)
    #expect(line.retexted("   ") == line)
}

@Test func retimeScalesWordsAndNormalizeStopsOverlap() {
    let a = CaptionLine(words: [w("a", 0, 1), w("b", 1, 2)]).retimed(start: 10, end: 11)
    #expect(a.words == [w("a", 10, 10.5), w("b", 10.5, 11)])
    let b = Captions.manual("late line", at: 10.6)
    let out = Captions.normalized([b, a])
    #expect(out[0].start == 10 && abs(out[0].end - 10.6) < 1e-9 && out[1].start == 10.6)
}

@Test func displayUppercasesAndStripsPunctuation() {
    #expect(Captions.display("don't,", uppercase: true) == "DON'T")
    #expect(Captions.display("\"go!\"", uppercase: true) == "GO")
    #expect(Captions.display("Go.", uppercase: false) == "Go.")
    #expect(CaptionStyle.allCases.filter(\.uppercase).count * 10 >= CaptionStyle.allCases.count * 9)  // ≥ 90% caps
}

@Test func parsesWhisperTokensWithDTW() throws {
    let json = """
    {"transcription":[{"offsets":{"from":0,"to":4000},"tokens":[
      {"text":"[_BEG_]","offsets":{"from":0,"to":0},"t_dtw":-1},
      {"text":" Only","offsets":{"from":0,"to":500},"t_dtw":386},
      {"text":" ab","offsets":{"from":500,"to":800},"t_dtw":430},
      {"text":"leton","offsets":{"from":800,"to":900},"t_dtw":450},
      {"text":",","offsets":{"from":900,"to":950},"t_dtw":455},
      {"text":" -","offsets":{"from":950,"to":990},"t_dtw":-1},
      {"text":" love","offsets":{"from":1000,"to":1500},"t_dtw":-1},
      {"text":"[_TT_200]","offsets":{"from":4000,"to":4000},"t_dtw":-1}]}]}
    """
    let words = Captions.applyDictionary(try Captions.words(fromWhisperJSON: Data(json.utf8)), ["Ableton"])
    #expect(words.map(\.text) == ["Only", "Ableton,", "love"])
    #expect(words[0].start == 3.86 && words[1].start == 4.3 && words[0].end == 4.3)
    #expect(words[2].start == 4.3)  // token time 1.0 s is earlier than the DTW word before it: kept monotonic
    #expect(abs(words[2].end - 4.42) < 1e-9)  // min hold 0.12 s past the segment end
}

@Test func rebasesVADTokenTimesAndDropsHallucinations() throws {
    // VAD output: the segment sits at 4.55 s on the real clock, its tokens on the speech-only clock from 0.
    let json = """
    {"transcription":[
      {"offsets":{"from":0,"to":1000},"tokens":[{"text":" Gracias.","offsets":{"from":0,"to":900},"t_dtw":-1}]},
      {"offsets":{"from":4550,"to":6000},"tokens":[
        {"text":" Fire","offsets":{"from":0,"to":800},"t_dtw":26},
        {"text":" burn","offsets":{"from":1120,"to":1600},"t_dtw":106}]}]}
    """
    let words = try Captions.words(fromWhisperJSON: Data(json.utf8))
    #expect(words.map(\.text) == ["Fire", "burn"])
    #expect(abs(words[0].start - 4.81) < 1e-9 && abs(words[1].start - 5.61) < 1e-9)
}

@Test func phraseEndingWordStaysOnItsLine() {
    let words = ["never", "fought", "to", "play."].enumerated().map { w($1, Double($0) * 0.3, Double($0) * 0.3 + 0.3) }
    #expect(Captions.group(words).map(\.text) == ["never fought to play."])
}

@Test func lyricsReplaceMisheardWordsAndKeepTiming() {
    let text = "[Intro]\nSomething before this\n\n[Chorus]\nOnly love, never hesitate\nHold the flower all day\n[Outro]\nAfter the clip"
    // Recognizer: one wrong word ("flown"), one missed ("the"), one extra ("um").
    let heard = [w("only", 1, 1.3), w("love,", 1.3, 1.8), w("never", 1.9, 2.1), w("hesitate.", 2.1, 3),
                 w("um", 3.1, 3.2), w("hold", 3.5, 3.8), w("flown", 4.2, 4.6), w("all", 4.6, 4.9), w("day", 4.9, 5.5)]
    let lines = Lyrics.align(heard, to: text)!
    #expect(lines.map(\.text) == ["Only love, never hesitate", "Hold the flower all day"])
    #expect(lines[0].start == 1 && lines[1].words[2].start == 4.2)
    #expect(lines[1].words[1].start >= 3.8 && lines[1].words[1].end <= 4.2)  // "the" fills the gap
    #expect(Lyrics.align([w("totally", 0, 1), w("unrelated", 1, 2)], to: text) == nil)
}

@Test func lengthBreakCarriesLeadInWordToNextLine() {
    let words = ["then", "I", "layer", "the", "vocal", "chop"].enumerated().map { w($1, Double($0) * 0.3, Double($0) * 0.3 + 0.3) }
    #expect(Captions.group(words).map(\.text) == ["then I layer", "the vocal chop"])
}

@Test func spreadNeverProducesNegativeDurations() {
    #expect(Captions.spread([], from: 1, to: 2).isEmpty)
    let clamped = Captions.spread(["one", "two"], from: 5.0, to: 4.5)
    #expect(clamped.count == 2)
    #expect(clamped[0].start == 5.0 && clamped[0].end > clamped[0].start)
    #expect(clamped[1].start >= clamped[0].end && clamped[1].end > clamped[1].start)
}

@Test func lyricsRecoverLeadingAndTrailingMisheardWords() {
    let text = "[Chorus]\nLights go down when the bass drops\nHold on tight till the morning comes"
    // Opening two words ("Lights go") misheard as "Mice oh", trailing word ("comes") misheard as "hum".
    let heard = [
        w("mice", 0.5, 0.7), w("oh", 0.7, 0.9),
        w("down", 1.0, 1.3), w("when", 1.3, 1.5), w("the", 1.5, 1.7), w("bass", 1.7, 2.0), w("drops", 2.0, 2.4),
        w("hold", 2.6, 2.9), w("on", 2.9, 3.1), w("tight", 3.1, 3.4), w("till", 3.4, 3.6), w("the", 3.6, 3.8), w("morning", 3.8, 4.2), w("hum", 4.2, 4.6),
    ]
    let lines = Lyrics.align(heard, to: text)!
    let joined = lines.map(\.text).joined(separator: " ")
    #expect(joined == "Lights go down when the bass drops Hold on tight till the morning comes")
    #expect(lines.first?.start == 0.5)
    for line in lines {
        for word in line.words {
            #expect(word.end > word.start)
        }
    }
}

@Test func coincidentManualLinesStayVisibleAndOrdered() {
    let a = Captions.manual("first", at: 1)
    let b = Captions.manual("second", at: 1)
    let lines = Captions.normalized([a, b])
    #expect(lines[0].end <= lines[1].start)
    #expect(lines[1].end > lines[1].start)
    let edited = lines[0].retexted("now with many words")
    #expect(abs(edited.end - lines[0].end) < 0.00001)
}

@Test func captionSourcesRespectSyncAndRoundTrip() throws {
    var clip = Clip(url: URL(fileURLWithPath: "/camera.mov"))
    clip.analysis = ClipAnalysis(masterPath: "/live.wav", offset: 3)
    clip.edit.nudge = -0.25
    clip.edit.vocalPath = "/voice.wav"
    #expect(Transcriber.source(for: clip).url.path == "/voice.wav")
    clip.edit.captionSource = .music
    #expect(Transcriber.source(for: clip).url.path == "/live.wav")
    #expect(Transcriber.source(for: clip).offset == 2.75)
    clip.edit.captionSource = .camera
    let saved = try JSONEncoder().encode(clip.edit)
    clip.edit = try JSONDecoder().decode(ClipEdit.self, from: saved)
    #expect(Transcriber.source(for: clip).url == clip.url)
    #expect(Transcriber.source(for: clip).offset == 0)
    #expect(Transcriber.source(for: clip).lyricsKey == clip.url.path)
}

@Test func staleOrEmptyTranscriptsCannotEraseEdits() {
    let original = [Captions.manual("original", at: 0)]
    let manual = [Captions.manual("corrected", at: 0)]
    let detected = [Captions.manual("detected", at: 0)]
    #expect(!Captions.canReplace(original, snapshot: original, with: []))
    #expect(!Captions.canReplace(manual, snapshot: original, with: detected))
    #expect(Captions.canReplace(original, snapshot: original, with: detected))
}

@Test func recognitionStaysInsideMediaAndSkipsGaps() {
    let words = [w("early", 0.84, 1.4), w("overlap", 1.9, 2.1), w("gap", 3, 3.5), w("late", 4, 5.1)]
    #expect(Captions.bounded(words, to: [4..<5, 1..<2, 1.5..<2.5]) == [
        w("early", 1, 1.4), w("overlap", 1.9, 2.1), w("late", 4, 5)
    ])
}

@Test func activeCaptionClearsCleanlyAfterPunchCutAndMultiWordLines() {
    let lines = [
        CaptionLine(words: [w("FOLLOW", 1.0, 1.3), w("ME", 1.3, 1.5)]),
        CaptionLine(words: [w("DON'T", 4.0, 4.3), w("YOU", 4.3, 4.5)]),
    ]
    // Punch stays continuous across back-to-back words, fades out over 60 ms after "ME", then disappears completely.
    #expect(Captions.active(in: lines, style: .punch, at: 0.99) == nil)
    #expect(Captions.active(in: lines, style: .punch, at: 1.29)?.exit == 1)
    #expect(Captions.active(in: lines, style: .punch, at: 1.45)?.exit == 1)
    let fading = Captions.active(in: lines, style: .punch, at: 1.53)
    #expect(fading != nil && fading!.exit > 0 && fading!.exit < 1)
    #expect(Captions.active(in: lines, style: .punch, at: 1.56) == nil)
    #expect(Captions.active(in: lines, style: .punch, at: 3.0) == nil)

    // Cut disappears immediately at word.end with no fade or linger.
    #expect(Captions.active(in: lines, style: .cut, at: 1.49)?.exit == 1)
    #expect(Captions.active(in: lines, style: .cut, at: 1.50) == nil)

    // Multi-word styles hold 0.6 s then return nil so export skips empty frames.
    #expect(Captions.active(in: lines, style: .rise, at: 1.95)?.exit == 1)
    let multiFade = Captions.active(in: lines, style: .rise, at: 2.04)
    #expect(multiFade != nil && multiFade!.exit > 0 && multiFade!.exit < 1)
    #expect(Captions.active(in: lines, style: .rise, at: 2.10) == nil)

    // Empty following lines must not hide the active line.
    let withEmpty = [lines[0], CaptionLine(words: []), lines[1]]
    #expect(Captions.active(in: withEmpty, style: .punch, at: 1.45)?.exit == 1)
    #expect(Captions.active(in: withEmpty, style: .rise, at: 1.95)?.exit == 1)
}
