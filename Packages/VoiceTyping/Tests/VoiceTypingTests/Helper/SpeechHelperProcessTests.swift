import Darwin
import Foundation
import Testing
@testable import VoiceTyping

@Suite struct SpeechHelperProcessTests {
    @Test func soundAndHotWordsArriveUnchanged() async throws {
        let client = FakeHelper.client()
        // More than a pipe can hold.
        let samples = (0..<200_000).map { Int16(truncatingIfNeeded: $0 &* 7) }
        let report = try await client.report("Zürich", "巧麦 \"x\"\n", samples: samples)
        #expect(report.samples == samples)
        #expect(report.hotWords == ["Zürich", "巧麦 \"x\"\n"])
        #expect(report.language == "en")
        #expect(report.threads == 3)
    }

    @Test func answersFindTheirRequests() async throws {
        let client = FakeHelper.client()
        try await withThrowingTaskGroup(of: (Int16, [Int16]).self) { group in
            for number in 0..<Int16(20) {
                group.addTask { (number, try await client.report("split", samples: [number]).samples) }
            }
            for try await (number, samples) in group { #expect(samples == [number]) }
        }
    }

    @Test func linesThatAreNoAnswersAreSkippedAndNotLogged() async throws {
        let log = FakeHelper.Log()
        #expect(try await FakeHelper.client(log: log).report("garbage").samples == [1])
        #expect(log.lines.contains("The speech helper sent 7 bytes that are not an answer"))
        #expect(!log.lines.contains { $0.contains("json") })
    }

    @Test func messagesOfTheHelperAreLogged() async throws {
        let log = FakeHelper.Log()
        try await FakeHelper.client(log: log).load(FakeHelper.model("a"))
        #expect(await FakeHelper.eventually { log.lines.contains("Speech helper: ready for tests") })
        #expect(log.lines.contains("Speech helper fake 1 is running"))
    }

    @Test func anErrorOfTheHelperIsPassedOn() async throws {
        await #expect(throws: SpeechEngineError.failed("failed: It did not work")) {
            try await FakeHelper.client().report("fail")
        }
    }

    // MARK: - Crashes

    @Test func aCrashFailsEverythingAtOnceAndTheNextCallStartsAgain() async throws {
        let client = FakeHelper.client()
        let first = try await client.report()
        let crash = Task { try await client.report("slow", "crash") }
        try await Task.sleep(nanoseconds: 50_000_000)
        // These two wait behind it.
        let others = [Task { try await client.report() }, Task { try await client.report() }]
        let time = await FakeHelper.seconds {
            for call in [crash] + others {
                await #expect(throws: SpeechEngineError.engineStopped) { try await call.value }
            }
        }
        #expect(time < 2)
        let second = try await client.report()
        #expect(second.pid != first.pid)
        #expect(second.history == ["load a"])
        #expect(!FakeHelper.processExists(first.pid))
    }

    @Test func aDeadHelperIsCleanedUp() async throws {
        let connection = try await FakeHelper.connection()
        kill(connection.processID, SIGKILL)
        await connection.waitForExit()
        #expect(!connection.isUsable)
        #expect(!FakeHelper.processExists(connection.processID))
    }

    /// The write fails, and must not end the app with SIGPIPE.
    @Test func aHelperThatStopsListeningIsReplaced() async throws {
        let connection = try await FakeHelper.connection(["--deaf"])
        let time = await FakeHelper.seconds {
            await #expect(throws: SpeechEngineError.engineStopped) {
                try await connection.answer(to: SpeechHelperRequest(.unload, model: "a"), timeout: 10)
            }
        }
        #expect(time < 2)
        await connection.waitForExit()
    }

    @Test func aHelperThatDiesAgainAndAgainIsStartedLessOften() async throws {
        let log = FakeHelper.Log()
        let process = FakeHelper.process(["--crash-on", "hello"], log: log)
        func starts() -> Int { log.lines.filter { $0.contains("ended with signal 9") }.count }
        for expected in [1, 2] {
            await #expect(throws: SpeechEngineError.engineStopped) { try await process.connection() }
            #expect(starts() == expected)
        }
        // The third start has to wait, and the calls until then fail at once.
        let time = await FakeHelper.seconds {
            for _ in 0..<20 {
                await #expect(throws: SpeechEngineError.engineStopped) { try await process.connection() }
            }
        }
        #expect(time < 0.2)
        #expect(starts() == 2)
        #expect(await FakeHelper.eventually {
            _ = try? await process.connection()
            return starts() == 3
        })
    }

    @Test func recognizedTextEndsTheRowOfFailures() async throws {
        let client = FakeHelper.client()
        for _ in 0..<4 {
            _ = try await client.report()
            await #expect(throws: SpeechEngineError.engineStopped) { try await client.report("crash") }
        }
    }

    @Test func aMissingProgramIsReported() async throws {
        let process = SpeechHelperProcess(program: URL(fileURLWithPath: "/nowhere/helper")) { _ in }
        await #expect(throws: SpeechEngineError.engineUnavailable) { try await process.connection() }
    }

    @Test func anotherProtocolIsRefused() async throws {
        await #expect(throws: SpeechEngineError.self) {
            try await FakeHelper.process(["--protocol", "2"]).connection()
        }
    }

    // MARK: - Helpers that hang

    @Test func aHelperThatDoesNotAnswerIsReplaced() async throws {
        var timing = FakeHelper.timing
        timing.answer = 0.3
        let log = FakeHelper.Log()
        let client = FakeHelper.client(timing: timing, log: log)
        let first = try await client.report()
        let waiting = Task {
            try await Task.sleep(nanoseconds: 150_000_000)
            _ = try await client.report()
        }
        await #expect(throws: SpeechEngineError.timedOut) { try await client.report("hang") }
        await #expect(throws: SpeechEngineError.engineStopped) { try await waiting.value }
        #expect(log.lines.contains("The speech helper did not answer to transcribe in time and is stopped"))
        #expect(try await client.report().pid != first.pid)
        #expect(await FakeHelper.eventually { !FakeHelper.processExists(first.pid) })
    }

    @Test func aHelperThatDoesNotSayHelloTimesOut() async throws {
        var timing = FakeHelper.timing
        timing.start = 0.2
        await #expect(throws: SpeechEngineError.timedOut) {
            try await FakeHelper.process(["--hang-on", "hello"], timing: timing).connection()
        }
    }

    @Test func aBusyHelperDoesNotBlockTheCaller() async throws {
        let connection = try await FakeHelper.connection(["--hang-on", "live.cancel"])
        connection.send(SpeechHelperRequest(.liveCancel, session: 1))
        let sound = SpeechAudio(samples: Array(repeating: 1, count: 100_000))
        let time = await FakeHelper.seconds {
            for _ in 0..<30 { connection.send(SpeechHelperRequest(.liveAudio, session: 1), audio: sound) }
        }
        #expect(time < 0.5)
        // The helper still has not read anything, and ends all the same.
        connection.close(within: 0.1)
        await connection.waitForExit()
        #expect(!FakeHelper.processExists(connection.processID))
    }

    @Test func aCancelledCallReturnsAtOnce() async throws {
        let client = FakeHelper.client()
        try await client.load(FakeHelper.model("a"))
        let call = Task { try await client.report("mute") }
        try await Task.sleep(nanoseconds: 50_000_000)
        call.cancel()
        await #expect(throws: CancellationError.self) { try await call.value }
        #expect(try await client.report().samples == [1])
    }

    // MARK: - The end

    @Test func closingWaitsForTheAnswersThatAreOnTheirWay() async throws {
        let log = FakeHelper.Log()
        let client = FakeHelper.client(log: log)
        let first = try await client.report()
        async let last = client.report("slow")
        try await Task.sleep(nanoseconds: 100_000_000)
        await client.stop()
        #expect(!FakeHelper.processExists(first.pid))
        #expect(try await last.pid == first.pid)
        // It ended by itself, because its input was closed.
        #expect(!log.lines.contains { $0.contains("ended with") })
        #expect(try await client.report().history == ["load a"])
    }

    @Test func otherProgramsDoNotKeepTheHelperOpen() async throws {
        let client = FakeHelper.client()
        let report = try await client.report()
        #expect(report.leakedFiles == [])
        // Unlike `Process`, this hands every open file to the new program that is not marked to be closed.
        var other: pid_t = 0
        var arguments: [UnsafeMutablePointer<CChar>?] = [strdup("sleep"), strdup("10"), nil]
        #expect(posix_spawn(&other, "/bin/sleep", nil, nil, &arguments, nil) == 0)
        defer {
            kill(other, SIGKILL)
            waitpid(other, nil, 0)
            arguments.forEach { free($0) }
        }
        // If its input stayed open, it would have to be killed after two seconds.
        #expect(await FakeHelper.seconds { await client.stop() } < 1.5)
        #expect(!FakeHelper.processExists(report.pid))
    }

    @Test func theHelperEndsWithItsOwner() async throws {
        var client: SpeechHelperClient? = FakeHelper.client()
        let id = try #require(try await client?.report().pid)
        client = nil
        #expect(await FakeHelper.eventually { !FakeHelper.processExists(id) })
    }

    @Test func theHelperEndsWhenTheAppCrashes() async throws {
        let app = Process()
        let output = Pipe()
        app.executableURL = FakeHelper.program
        app.arguments = ["--app"]
        app.standardOutput = output
        try app.run()
        let line = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        let helper = try #require(Int32(line.trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(FakeHelper.processExists(helper))
        kill(app.processIdentifier, SIGKILL)
        #expect(await FakeHelper.eventually { !FakeHelper.processExists(helper) })
    }
}
