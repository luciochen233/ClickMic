import Foundation
import Testing
@testable import VoiceTyping

@Suite struct HelperLiveRecognitionTests {
    /// The fake helper answers every piece of sound with the first sample of all pieces so far.
    private static func start(_ orders: String..., client: SpeechHelperClient) async throws -> any LiveRecognition {
        try await client.startLive(language: "en", hotWords: orders, model: FakeHelper.model("a"))
    }

    @Test func soundKeepsItsOrderAndTheLastTextIsComplete() async throws {
        let live = try await Self.start(client: FakeHelper.client())
        for number in 1...500 { live.append(SpeechAudio(samples: [Int16(number), 0, 0])) }
        live.finish()
        var last = LiveText()
        for try await text in live.updates { last = text }
        #expect(last == LiveText(settled: (1...500).map(String.init).joined(separator: " ")))
    }

    @Test func textsComeWhileSomeoneIsSpeaking() async throws {
        let live = try await Self.start(client: FakeHelper.client())
        var updates = live.updates.makeAsyncIterator()
        live.append(SpeechAudio(samples: [1]))
        #expect(try await updates.next() == LiveText(open: "1"))
        live.append(SpeechAudio(samples: [2]))
        #expect(try await updates.next() == LiveText(settled: "1", open: " 2"))
        live.finish()
        #expect(try await updates.next() == LiveText(settled: "1 2"))
        #expect(try await updates.next() == nil)
    }

    @Test func theLastTextHasNothingOpen() async throws {
        let live = try await Self.start("leave-open", client: FakeHelper.client())
        for number in 1...2 { live.append(SpeechAudio(samples: [Int16(number)])) }
        live.finish()
        var last = LiveText()
        for try await text in live.updates { last = text }
        #expect(last == LiveText(settled: "1 2"))
    }

    @Test func silenceEndsWithoutText() async throws {
        let live = try await Self.start(client: FakeHelper.client())
        live.finish()
        for try await text in live.updates { Issue.record("Unexpected text: \(text)") }
    }

    @Test func cancelEndsAtOnce() async throws {
        let client = FakeHelper.client()
        let live = try await Self.start(client: client)
        var updates = live.updates.makeAsyncIterator()
        live.append(SpeechAudio(samples: [1]))
        #expect(try await updates.next() == LiveText(open: "1"))
        live.cancel()
        #expect(try await updates.next() == nil)
        // Nothing of this does any harm.
        live.append(SpeechAudio(samples: [2]))
        live.finish()
        live.cancel()
        #expect(try await updates.next() == nil)
        #expect(try await client.report().samples == [1])
    }

    @Test func cancelAlsoEndsTheWaitForTheLastText() async throws {
        let live = try await Self.start("hang", client: FakeHelper.client())
        live.append(SpeechAudio(samples: [1]))
        live.finish()
        live.cancel()
        let time = try await FakeHelper.seconds { for try await _ in live.updates {} }
        #expect(time < 1)
    }

    @Test func aCrashFailsEverySession() async throws {
        let client = FakeHelper.client()
        let bystander = try await Self.start(client: client)
        let live = try await Self.start("crash", client: client)
        live.append(SpeechAudio(samples: [1]))
        for session in [bystander, live] {
            await #expect(throws: SpeechEngineError.engineStopped) { for try await _ in session.updates {} }
            session.append(SpeechAudio(samples: [1]))
            session.finish()
        }
        let next = try await Self.start(client: client)
        next.append(SpeechAudio(samples: [5]))
        var updates = next.updates.makeAsyncIterator()
        #expect(try await updates.next() == LiveText(open: "5"))
    }

    @Test func anErrorEndsOnlyItsSession() async throws {
        let client = FakeHelper.client()
        let healthy = try await Self.start(client: client)
        let live = try await Self.start("live-error", client: client)
        live.append(SpeechAudio(samples: [1]))
        await #expect(throws: SpeechEngineError.failed("failed")) { for try await _ in live.updates {} }
        healthy.append(SpeechAudio(samples: [7]))
        var updates = healthy.updates.makeAsyncIterator()
        #expect(try await updates.next() == LiveText(open: "7"))
    }

    @Test func aHelperThatHangsAtTheEndTimesOut() async throws {
        var timing = FakeHelper.timing
        timing.answer = 0.3
        let live = try await Self.start("hang", client: FakeHelper.client(timing: timing))
        live.finish()
        await #expect(throws: SpeechEngineError.timedOut) { for try await _ in live.updates {} }
    }

    @Test func aSessionThatCannotStartThrows() async throws {
        await #expect(throws: SpeechEngineError.failed("failed")) {
            try await Self.start("fail", client: FakeHelper.client())
        }
    }

    // MARK: - Consumers that stop listening

    @Test func aCancelledConsumerEndsTheSession() async throws {
        let client = FakeHelper.client()
        let live = try await Self.start(client: client)
        let consumer = Task { for try await _ in live.updates {} }
        live.append(SpeechAudio(samples: [1]))
        try await Task.sleep(nanoseconds: 50_000_000)
        consumer.cancel()
        try? await consumer.value
        live.append(SpeechAudio(samples: [2]))
        live.finish()
        #expect(try await client.report().samples == [1])
    }

    @Test func textsMayBeIgnored() async throws {
        let client = FakeHelper.client()
        let live = try await Self.start(client: client)
        live.append(SpeechAudio(samples: [0]))
        for try await _ in live.updates { break }
        for number in 1...200 { live.append(SpeechAudio(samples: [Int16(number)])) }
        live.finish()
        #expect(try await client.report().samples == [1])
    }

    @Test func aForgottenSessionIsCancelled() async throws {
        let client = FakeHelper.client()
        var live: (any LiveRecognition)? = try await Self.start(client: client)
        let updates = try #require(live?.updates)
        live = nil
        #expect(live == nil)
        for try await text in updates { Issue.record("Unexpected text: \(text)") }
    }

    @Test func theLastTextAlsoComesIfOnlyTheStreamIsLeft() async throws {
        let client = FakeHelper.client()
        var live: (any LiveRecognition)? = try await Self.start(client: client)
        let updates = try #require(live?.updates)
        live?.append(SpeechAudio(samples: [1]))
        live?.finish()
        live = nil
        #expect(live == nil)
        var last = LiveText()
        for try await text in updates { last = text }
        #expect(last == LiveText(settled: "1"))
    }
}
