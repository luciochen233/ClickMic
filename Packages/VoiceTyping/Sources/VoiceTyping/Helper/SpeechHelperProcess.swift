import Foundation

/// How long a speech helper may take, in seconds.
package struct SpeechHelperTiming: Sendable {
    package var start: TimeInterval = 20
    package var load: TimeInterval = 60
    /// For everything else. Recognition may take longer the longer the sound is. Shorter than a session waits, so that
    /// a helper that hangs is replaced while the session can still ask the new one.
    package var answer: TimeInterval = 8
    /// For the end, before the helper is killed.
    package var stop: TimeInterval = 2
    /// The first new start after a failure is immediate, the second one waits this long, and every further one
    /// twice as long as the one before.
    package var restart: TimeInterval = 1
    package var longestRestart: TimeInterval = 60
    package init() {}
}

/// Runs a speech helper: starts it when it is needed, and again after it has died.
package actor SpeechHelperProcess {
    static let protocolVersion = 1

    private struct Run {
        let connection: SpeechHelperConnection
        /// Ends when the helper has said hello.
        let ready: Task<Void, any Error>
    }

    package nonisolated let program: URL
    package nonisolated let timing: SpeechHelperTiming
    nonisolated let log: @Sendable (String) -> Void
    private let arguments: [String]
    private var run: Run?
    /// How often the helper failed in a row without recognizing anything.
    private var failures = 0
    private var nextStart = DispatchTime(uptimeNanoseconds: 0)

    package init(
        program: URL, arguments: [String] = [], timing: SpeechHelperTiming = SpeechHelperTiming(),
        log: @escaping @Sendable (String) -> Void
    ) {
        self.program = program
        self.arguments = arguments
        self.timing = timing
        self.log = log
    }

    deinit { run?.connection.close(within: timing.stop) }

    /// The helper that is running, or a new one. Throws `engineStopped` without a new start if the helper has just
    /// failed several times in a row.
    package func connection() async throws -> SpeechHelperConnection {
        let run = try currentRun()
        try await run.ready.value
        return run.connection
    }

    /// Asks the helper to end and returns it, so that the caller can wait for that. The next call starts a new one.
    @discardableResult
    package func close() -> SpeechHelperConnection? {
        let connection = run?.connection
        forgetRun()
        connection?.close(within: timing.stop)
        return connection
    }

    private func currentRun() throws -> Run {
        if let run, run.connection.isUsable { return run }
        forgetRun()
        guard DispatchTime.now() >= nextStart else { throw SpeechEngineError.engineStopped }

        let connection: SpeechHelperConnection
        do {
            connection = try SpeechHelperConnection(program: program, arguments: arguments, log: log)
        } catch {
            log("The speech helper cannot be started: \(error.localizedDescription)")
            throw SpeechEngineError.engineUnavailable
        }
        let ready = Task { [timing, log] in
            do {
                let hello = try await connection.answer(to: SpeechHelperRequest(.hello), timeout: timing.start)
                guard hello.protocol == Self.protocolVersion else {
                    throw SpeechEngineError.failed("The speech helper speaks another protocol.")
                }
                log("Speech helper \(hello.engine ?? "?") \(hello.version ?? "?") is running")
            } catch {
                connection.giveUp()
                throw error
            }
        }
        let run = Run(connection: connection, ready: ready)
        self.run = run
        return run
    }

    private func forgetRun() {
        guard let connection = run?.connection else { return }
        run = nil
        if connection.hasWorked { failures = 0 }
        guard let failedAt = connection.failedAt else { return }
        failures += 1
        let pause = failures == 1 ? 0 : min(timing.restart * pow(2, Double(failures - 2)), timing.longestRestart)
        nextStart = failedAt + pause
    }
}
