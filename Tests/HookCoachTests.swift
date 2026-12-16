import Foundation
import Testing

@Test func hookCoachPromptIncludesTimingTranscriptAndVoiceRules() {
    let ctx = HookCoach.Context(
        clipName: "club-set-01",
        duration: 16.5,
        bpm: 128.2,
        dropTime: 7.5,
        transcript: "Watch the crowd when the bass switches",
        trackTitle: "Midnight Pulse",
        artist: "Dame",
        voiceRules: "Keep it dry and understated."
    )
    let prompt = HookCoach.buildPrompt(ctx)
    #expect(prompt.contains("128 BPM"))
    #expect(prompt.contains("7.5 s"))
    #expect(prompt.contains("Midnight Pulse by Dame"))
    #expect(prompt.contains("Watch the crowd"))
    #expect(prompt.contains("Keep it dry and understated."))
}

@Test func hookCoachParsesStrictFencedAndFallbackResponses() throws {
    let fenced = """
    Here are your options:
    ```json
    {"hooks": ["Wait for the switch at 0:07", "Tested this unreleased edit live", "How one filter flips the room"], "caption": "Dropped this unreleased bootleg at 2am.\\nSend this to someone who needs the ID."}
    ```
    """
    let r1 = try HookCoach.parseResponse(fenced)
    #expect(r1.hooks.count == 3)
    #expect(r1.hooks[0] == "Wait for the switch at 0:07")
    #expect(r1.caption.contains("unreleased bootleg"))

    let plain = """
    1. Wait for the bar 5 switch
    2. Built this groove in 20 minutes
    3. Why this bassline hits harder live
    Caption: Made this right before soundcheck. Save it for the weekend.
    """
    let r2 = try HookCoach.parseResponse(plain)
    #expect(r2.hooks == ["Wait for the bar 5 switch", "Built this groove in 20 minutes", "Why this bassline hits harder live"])
    #expect(r2.caption.contains("right before soundcheck"))

    #expect(throws: HookCoachError.self) {
        _ = try HookCoach.parseResponse("   ")
    }

    // Prose containing unrelated braces must not break balanced JSON scanning.
    let withProseBraces = """
    Note: {tempo} was 128 BPM.
    {"hooks": ["Wait for bar 5", "Studio bounce test", "Why this synth cuts"], "caption": "Out Friday."}
    """
    let r3 = try HookCoach.parseResponse(withProseBraces)
    #expect(r3.hooks.count == 3)
    #expect(r3.caption == "Out Friday.")
}
