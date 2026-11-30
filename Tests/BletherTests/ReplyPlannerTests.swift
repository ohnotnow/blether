import XCTest
@testable import Blether

private struct StubClassifier: ToneClassifier {
    let result: Result<Tone, Error>
    let counter = Counter()
    final class Counter: @unchecked Sendable { var calls = 0 }
    func classify(_ text: String) async throws -> Tone {
        counter.calls += 1
        return try result.get()
    }
}

final class ReplyPlannerTests: XCTestCase {
    private let llm = FakeLLM()
    private lazy var planner = ReplyPlanner(llm: llm)
    private let short = "Done. Two files changed and the tests pass."
    private let long = Array(repeating: "word", count: 70).joined(separator: " ")

    private func plan(_ text: String, monologue: Persona? = .marvin, main: Persona? = nil, preamble: Bool = true, mainReply: Bool = true, cap: Int = 800) async -> [PlannedClip] {
        await planner.plan(text, monologuePersona: monologue, mainPersona: main, includePreamble: preamble, includeMain: mainReply, mainCap: cap)
    }

    func testClassifierColoursTheMainClipOnly() async {
        let classifier = StubClassifier(result: .success(.sad))
        let clips = await planner.plan(short, monologuePersona: .marvin, mainPersona: nil, includePreamble: true, includeMain: true, mainCap: 800, classifier: classifier)
        XCTAssertEqual(clips.map(\.tone), [nil, .sad])
        XCTAssertEqual(classifier.counter.calls, 1)
    }

    func testClassifierFailureIsSilentAndNeutral() async {
        let classifier = StubClassifier(result: .failure(URLError(.cannotConnectToHost)))
        let clips = await planner.plan(short, monologuePersona: nil, mainPersona: nil, includePreamble: false, includeMain: true, mainCap: 800, classifier: classifier)
        XCTAssertEqual(clips, [PlannedClip(text: short, role: .main, tone: nil)])
        XCTAssertFalse(clips[0].text.contains("Heads up"))
    }

    func testClassifierIsNotCalledWhenTheReplyIsOff() async {
        let classifier = StubClassifier(result: .success(.sad))
        _ = await planner.plan(long, monologuePersona: .marvin, mainPersona: nil, includePreamble: true, includeMain: false, mainCap: 800, classifier: classifier)
        XCTAssertEqual(classifier.counter.calls, 0)
    }

    func testMarkupHintReplacesTheNoTagsRuleOnlyWhenGiven() async {
        _ = await planner.plan(long, monologuePersona: nil, mainPersona: nil, includePreamble: false, includeMain: true, mainCap: 800, markupHint: "You may wrap a span in [sighs].")
        XCTAssertTrue(llm.calls[0].system.contains("- You may wrap a span in [sighs]."), llm.calls[0].system)
        XCTAssertFalse(llm.calls[0].system.contains("inline tags or markup"), "a hint and the no-tags rule never share a prompt")
        XCTAssertTrue(Prompts.summary.contains("inline tags or markup"))
        _ = await plan(long, preamble: false)
        XCTAssertFalse(llm.calls[1].system.contains("[sighs]"))
        XCTAssertEqual(llm.calls[1].system, Prompts.summary, "no persona, no hint: the bare prompt")
    }

    func testShortenOffSpeaksALongReplyInFullAndNeverCallsTheSummariser() async {
        let clips = await planner.plan(long, monologuePersona: nil, mainPersona: nil, includePreamble: false, includeMain: true, mainCap: 3000, shorten: false)
        XCTAssertEqual(clips, [PlannedClip(text: long, role: .main)])
        XCTAssertEqual(llm.summaryCalls, 0)
    }

    func testShortenOffStillCapsTheReply() async {
        let text = Array(repeating: "abcdefghi", count: 400).joined(separator: " ")
        let clips = await planner.plan(text, monologuePersona: nil, mainPersona: nil, includePreamble: false, includeMain: true, mainCap: 3000, shorten: false)
        XCTAssertLessThanOrEqual(clips[0].text.count, 3001)
        XCTAssertTrue(clips[0].text.hasSuffix("…"))
    }

    func testMainClipUsesTheProvidersLargerCap() async {
        llm.summaryScript = { _ in "" }
        let text = Array(repeating: "abcdefghi", count: 200).joined(separator: " ")
        let clips = await plan(text, preamble: false, cap: 3000)
        XCTAssertEqual(clips[0].text, text, "2000 characters fit under a 3000 cap uncut")
    }

    func testMainOffReturnsOnlyThePreambleAndNeverSummarises() async {
        let clips = await plan(long, mainReply: false)
        XCTAssertEqual(clips.map(\.role), [.monologue])
        XCTAssertEqual(clips[0].text, "Oh joy, another reply ...")
        XCTAssertEqual(llm.summaryCalls, 0)
    }

    func testMainOffWithFailingPreambleReturnsNothing() async {
        llm.preambleScript = { _ in throw URLError(.cannotConnectToHost) }
        let clips = await plan(long, mainReply: false)
        XCTAssertEqual(clips, [])
        XCTAssertEqual(llm.summaryCalls, 0)
    }

    func testShortReplyGetsPreambleAndRawText() async {
        let clips = await plan(short)
        XCTAssertEqual(llm.preambleCalls, 1)
        XCTAssertEqual(llm.summaryCalls, 0)
        XCTAssertEqual(clips, [PlannedClip(text: "Oh joy, another reply ...", role: .monologue), PlannedClip(text: short, role: .main)])
    }

    func testLongReplyIsSummarised() async {
        let clips = await plan(long)
        XCTAssertEqual(llm.preambleCalls, 1)
        XCTAssertEqual(llm.summaryCalls, 1)
        XCTAssertEqual(clips.map(\.role), [.monologue, .main])
        XCTAssertEqual(clips[1].text, "Compressed.")
        XCTAssertEqual(llm.calls.first { $0.system.contains("Compress") }?.user, long)
    }

    func testNoPreambleWhenNotWanted() async {
        let clips = await plan(short, preamble: false)
        XCTAssertEqual(llm.preambleCalls, 0)
        XCTAssertEqual(clips, [PlannedClip(text: short, role: .main)])
    }

    func testNoPreambleWithoutAPersona() async {
        let clips = await plan(short, monologue: nil)
        XCTAssertEqual(llm.preambleCalls, 0)
        XCTAssertEqual(clips.count, 1)
    }

    func testPreambleIsCleanedToOneBareLine() async {
        llm.preambleScript = { _ in "\"Oh joy.\"\nSecond line" }
        let clips = await plan(short)
        XCTAssertEqual(clips[0].text, "Oh joy ...")
    }

    func testPreambleFailureIsHeardAsHeadsUp() async {
        llm.preambleScript = { _ in throw LLMError.emptyResponse }
        let clips = await plan(short)
        XCTAssertEqual(clips.count, 1)
        XCTAssertEqual(clips[0].text, "Heads up, the preamble call fell over. Raw reply coming up. " + short)
    }

    /// Matches marvinise in the old code: nothing usable means no preamble, not a heads-up.
    func testEmptyPreambleIsDroppedQuietly() async {
        llm.preambleScript = { _ in "\"\"" }
        let clips = await plan(short)
        XCTAssertEqual(clips, [PlannedClip(text: short, role: .main)])
    }

    func testSummaryFailureSpeaksRawTextWithHeadsUp() async {
        llm.summaryScript = { _ in throw LLMError.http(500, "boom") }
        let clips = await plan(long)
        XCTAssertEqual(clips.count, 2)
        XCTAssertTrue(clips[1].text.hasPrefix("Heads up, the summariser call fell over. Raw reply coming up. word word"))
    }

    func testBothFailuresAreNamed() async {
        llm.preambleScript = { _ in throw LLMError.emptyResponse }
        llm.summaryScript = { _ in throw LLMError.emptyResponse }
        let clips = await plan(long)
        XCTAssertEqual(clips.count, 1)
        XCTAssertTrue(clips[0].text.hasPrefix("Heads up, the preamble and summariser call fell over."))
    }

    func testEmptySummaryFallsBackToRawTextQuietly() async {
        llm.summaryScript = { _ in "  " }
        let clips = await plan(long, preamble: false)
        XCTAssertEqual(clips, [PlannedClip(text: long, role: .main)])
    }

    func testMainClipIsCappedAt800() async {
        llm.summaryScript = { _ in "" }
        let text = Array(repeating: "abcdefghi", count: 100).joined(separator: " ")
        let clips = await plan(text, preamble: false)
        // 100 words of 9 letters plus spaces: the cut lands at the last space under 800, then the ellipsis.
        XCTAssertEqual(clips[0].text, Array(repeating: "abcdefghi", count: 80).joined(separator: " ") + "…")
        XCTAssertLessThanOrEqual(clips[0].text.count, 801)
    }

    func testMainPersonaIsAddedToSummaryPrompt() async {
        _ = await plan(long, main: .marvin, preamble: false)
        XCTAssertTrue(llm.calls[0].system.contains("written in the voice of: Marvin the Paranoid Android"))
        _ = await plan(long, main: nil, preamble: false)
        XCTAssertFalse(llm.calls[1].system.contains("written in the voice of"))
    }
}
