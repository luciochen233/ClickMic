import Darwin
import Foundation
import os
import Testing
@testable import VoiceTyping

/// The program from Sources/FakeSpeechHelper, and what it answers.
enum FakeHelper {
    private final class Marker {}
    /// Built into the same folder as the tests.
    static let program = Bundle(for: Marker.self).bundleURL
        .deletingLastPathComponent().appendingPathComponent("FakeSpeechHelper")

    static let timing: SpeechHelperTiming = {
        var timing = SpeechHelperTiming()
        timing.restart = 0.3
        return timing
    }()

    static func process(
        _ arguments: [String] = [], timing: SpeechHelperTiming = timing, log: Log = Log()
    ) -> SpeechHelperProcess {
        SpeechHelperProcess(program: program, arguments: arguments, timing: timing, log: { log.add($0) })
    }

    /// A helper that nobody starts again.
    static func connection(_ arguments: [String] = []) async throws -> SpeechHelperConnection {
        let connection = try SpeechHelperConnection(program: program, arguments: arguments, log: { _ in })
        _ = try await connection.answer(to: SpeechHelperRequest(.hello), timeout: 20)
        return connection
    }

    static func client(
        _ arguments: [String] = [], timing: SpeechHelperTiming = timing, log: Log = Log()
    ) -> SpeechHelperClient {
        SpeechHelperClient(process: process(arguments, timing: timing, log: log), threads: 3, mostModels: 3)
    }

    /// A model whose only file is a program that is there for sure.
    static func model(_ name: String, isSmall: Bool = false) -> SpeechHelperClient.Model {
        SpeechHelperClient.Model(name: name, files: ["asr": program, "lid": program], isSmall: isSmall)
    }

    /// What the fake answers as the text of a recording.
    struct Report: Decodable {
        var pid: Int32
        var threads: Int?
        var language: String?
        var hotWords: [String]
        var samples: [Int16]
        var history: [String]
        var leakedFiles: [Int32]
        init(_ text: String) throws { self = try JSONDecoder().decode(Self.self, from: Data(text.utf8)) }
    }

    // MARK: - Tools

    final class Log: Sendable {
        private let storage = OSAllocatedUnfairLock(initialState: [String]())
        var lines: [String] { storage.withLock { $0 } }
        func add(_ line: String) { storage.withLock { $0.append(line) } }
    }

    /// Waits until something is true, at most five seconds.
    static func eventually(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<500 {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return await condition()
    }

    /// Also true for a dead process that nobody has cleaned up.
    static func processExists(_ id: Int32) -> Bool { kill(id, 0) == 0 }

    static func seconds(_ work: () async throws -> Void) async rethrows -> Double {
        let start = DispatchTime.now()
        try await work()
        return Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e9
    }
}

extension SpeechHelperClient {
    func report(_ order: String..., samples: [Int16] = [1], model: String = "a") async throws -> FakeHelper.Report {
        try FakeHelper.Report(await transcribe(
            SpeechAudio(samples: samples), language: "en", hotWords: order, model: FakeHelper.model(model)).text)
    }
}
