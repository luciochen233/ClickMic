import Darwin
import Foundation
import os

/// One run of a helper program, from its start to its end. `SpeechHelperProcess` starts a new one when needed.
///
/// `state` has its lock, `input` is only used on the queue `writing`, and the readers only on the queue `reading`.
package final class SpeechHelperConnection: @unchecked Sendable {
    typealias Completion = @Sendable (Result<SpeechHelperLine, SpeechEngineError>) -> Void

    enum SessionEvent: Sendable {
        case text(LiveText)
        case failed(SpeechEngineError)
    }

    private struct Waiting {
        var op: SpeechHelperRequest.Operation
        var completion: Completion
        var timer: DispatchWorkItem
    }

    private struct State {
        /// The helper was asked to end, or it is dead. Nothing new is accepted.
        var isClosed = false
        var hasExited = false
        var hasWorked = false
        var endedAt: DispatchTime?
        var lastID = 0
        var waiting: [Int: Waiting] = [:]
        var sessions: [Int: @Sendable (SessionEvent) -> Void] = [:]
        var exitWaiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let process = Process()
    private let log: @Sendable (String) -> Void
    private let reading = DispatchQueue(label: "SpeechHelper.reading", qos: .userInitiated)
    private let writing = DispatchQueue(label: "SpeechHelper.writing", qos: .userInitiated)
    private var input: Int32
    private var output: LineReader?
    private var errors: LineReader?

    /// Starts the program.
    package init(program: URL, arguments: [String], log: @escaping @Sendable (String) -> Void) throws {
        self.log = log
        let toHelper = try PipeEnds()
        let fromHelper = try PipeEnds()
        let messages = try PipeEnds()
        input = toHelper.write.take()

        process.executableURL = program
        process.arguments = arguments
        process.qualityOfService = .userInitiated
        process.standardInput = toHelper.read.handle
        process.standardOutput = fromHelper.write.handle
        process.standardError = messages.write.handle
        // A write to a dead helper must fail and not end the app with SIGPIPE.
        _ = fcntl(input, F_SETNOSIGPIPE, 1)

        output = LineReader(fromHelper.read.take(), longestLine: 4 << 20, on: reading) { [weak self] in
            self?.received($0)
        } onEnd: { [weak self] in
            self?.outputEnded()
        }
        errors = LineReader(messages.read.take(), longestLine: 2_000, on: reading) { line in
            log("Speech helper: " + String(decoding: line, as: UTF8.self))
        }

        // The process keeps `self` until it has ended.
        process.terminationHandler = { [self] process in
            reading.async { self.exited(process) }
        }
        // The helper's ends are closed here right after the start. Otherwise neither side would notice that the
        // other one is gone.
        try withExtendedLifetime((toHelper, fromHelper, messages)) {
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                Darwin.close(input)
                throw error
            }
        }
    }

    package var processID: Int32 { process.processIdentifier }
    /// False as soon as the helper is dead or asked to end.
    package var isUsable: Bool { state.withLockUnchecked { !$0.isClosed } }
    /// It has recognized something, so it is not broken in general.
    var hasWorked: Bool { state.withLockUnchecked(\.hasWorked) }
    /// Set if the helper died or was given up.
    var failedAt: DispatchTime? { state.withLockUnchecked(\.endedAt) }

    // MARK: - Requests

    /// Sends a request without waiting. `completion` is called once: with the answer, or with the reason why there
    /// is none. A helper that does not answer in time hangs, so it is stopped.
    func request(
        _ request: SpeechHelperRequest, audio: SpeechAudio? = nil, timeout: TimeInterval,
        completion: @escaping Completion
    ) {
        let id = state.withLockUnchecked { state -> Int? in
            guard !state.isClosed else { return nil }
            state.lastID += 1
            let id = state.lastID
            let timer = DispatchWorkItem { [weak self] in self?.timedOut(id) }
            state.waiting[id] = Waiting(op: request.op, completion: completion, timer: timer)
            // This clock stands still while the Mac sleeps.
            reading.asyncAfter(deadline: .now() + timeout, execute: timer)
            return id
        }
        guard let id else { return completion(.failure(.engineStopped)) }
        var request = request
        request.id = id
        send(request, audio: audio)
    }

    /// Sends a request and waits for the answer.
    package func answer(
        to request: SpeechHelperRequest, audio: SpeechAudio? = nil, timeout: TimeInterval
    ) async throws -> SpeechHelperLine {
        try Task.checkCancellation()
        let reply = Reply()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                reply.wait(continuation)
                self.request(request, audio: audio, timeout: timeout) { reply.resume($0.mapError { $0 as any Error }) }
            }
        } onCancel: {
            // The request goes on, so that a helper that hangs is still noticed.
            reply.resume(.failure(CancellationError()))
        }
    }

    /// Sends something without an answer, in the order of the calls. Never waits for the helper.
    func send(_ request: SpeechHelperRequest, audio: SpeechAudio? = nil) {
        writing.async { [self] in
            guard input >= 0 else { return }
            do throws(SpeechEngineError) {
                write(try request.frame(with: audio))
            } catch {
                log("A request was too long for the speech helper")
                if let id = request.id { complete(id, .failure(error)) }
            }
        }
    }

    // MARK: - Live sessions

    /// Everything the helper says about the new session goes to `handler`, in order.
    func addSession(_ handler: @escaping @Sendable (SessionEvent) -> Void) -> Int {
        state.withLockUnchecked { state in
            state.lastID += 1
            // Requests that follow fail, so the caller learns that way that the helper is gone.
            if !state.isClosed { state.sessions[state.lastID] = handler }
            return state.lastID
        }
    }

    func removeSession(_ id: Int) {
        state.withLockUnchecked { _ = $0.sessions.removeValue(forKey: id) }
    }

    // MARK: - The end

    /// Lets the helper answer the requests it already has and then end, and stops it if it takes too long.
    package func close(within seconds: TimeInterval) {
        state.withLockUnchecked { $0.isClosed = true }
        closeInputIfDone()
        reading.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.kill() }
    }

    /// The helper ends when its input does, also in the middle of a request.
    private func closeInputIfDone() {
        let isDone = state.withLockUnchecked { $0.isClosed && $0.waiting.isEmpty }
        if isDone { writing.async { [self] in closeInput() } }
    }

    /// Stops a helper that is of no use.
    func giveUp() {
        failEverything()
        reading.async { [weak self] in self?.kill() }
    }

    /// Returns when the program has ended.
    package func waitForExit() async {
        await withCheckedContinuation { continuation in
            let hasExited = state.withLockUnchecked { state in
                if !state.hasExited { state.exitWaiters.append(continuation) }
                return state.hasExited
            }
            if hasExited { continuation.resume() }
        }
    }

    private func timedOut(_ id: Int) {
        guard let waiting = take(id) else { return }
        log("The speech helper did not answer to \(waiting.op.rawValue) in time and is stopped")
        waiting.completion(.failure(.timedOut))
        giveUp()
    }

    private func outputEnded() {
        // Usually the helper is about to end. If it goes on without its output, it is of no use.
        reading.asyncAfter(deadline: .now() + 1) { [weak self] in self?.kill() }
    }

    private func kill() {
        if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
    }

    private func exited(_ process: Process) {
        process.terminationHandler = nil
        // Answers that the helper gave before it ended are still in the pipe.
        output?.readRest()
        errors?.readRest()
        let wasAsked = state.withLockUnchecked { $0.isClosed && $0.endedAt == nil }
        if !wasAsked {
            let reason = process.terminationReason == .uncaughtSignal ? "signal" : "status"
            log("The speech helper ended with \(reason) \(process.terminationStatus)")
        }
        failEverything(isFailure: !wasAsked)
        closeInputIfDone()
        let waiters = state.withLockUnchecked { state in
            state.hasExited = true
            defer { state.exitWaiters = [] }
            return state.exitWaiters
        }
        waiters.forEach { $0.resume() }
    }

    private func failEverything(isFailure: Bool = true) {
        let (waiting, sessions) = state.withLockUnchecked { state in
            state.isClosed = true
            if isFailure, state.endedAt == nil { state.endedAt = .now() }
            defer {
                state.waiting = [:]
                state.sessions = [:]
            }
            return (state.waiting.values, state.sessions.values)
        }
        for request in waiting {
            request.timer.cancel()
            request.completion(.failure(.engineStopped))
        }
        for handler in sessions { handler(.failed(.engineStopped)) }
    }

    // MARK: - Reading

    private func received(_ data: Data) {
        guard let line = try? JSONDecoder().decode(SpeechHelperLine.self, from: data) else {
            // The line itself could hold recognized text.
            if !data.isEmpty { log("The speech helper sent \(data.count) bytes that are not an answer") }
            return
        }
        if let event = line.event {
            received(line, event: event)
        } else if let id = line.id {
            complete(id, line.ok == true ? .success(line) : .failure(line.failure))
        }
    }

    private func received(_ line: SpeechHelperLine, event: String) {
        guard let id = line.session else { return }
        switch event {
        case "live":
            let handler = state.withLockUnchecked { $0.sessions[id] }
            handler?(.text(LiveText(settled: line.settled ?? "", open: line.open ?? "")))
        case "live.error":
            let handler = state.withLockUnchecked { $0.sessions.removeValue(forKey: id) }
            handler?(.failed(line.failure))
        default:
            break
        }
    }

    private func complete(_ id: Int, _ result: Result<SpeechHelperLine, SpeechEngineError>) {
        guard let waiting = take(id) else { return }
        if case .success = result, waiting.op == .transcribe || waiting.op == .liveFinish {
            state.withLockUnchecked { $0.hasWorked = true }
        }
        waiting.completion(result)
        closeInputIfDone()
    }

    private func take(_ id: Int) -> Waiting? {
        let waiting = state.withLockUnchecked { $0.waiting.removeValue(forKey: id) }
        waiting?.timer.cancel()
        return waiting
    }

    // MARK: - Writing

    private func write(_ data: Data) {
        data.withUnsafeBytes { bytes in
            var rest = bytes[...]
            while !rest.isEmpty {
                let count = Darwin.write(input, UnsafeRawBufferPointer(rebasing: rest).baseAddress, rest.count)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else {
                    // The helper is dead or does not listen any more.
                    closeInput()
                    return giveUp()
                }
                rest = rest.dropFirst(count)
            }
        }
    }

    private func closeInput() {
        guard input >= 0 else { return }
        Darwin.close(input)
        input = -1
    }
}

/// Hands one result to one waiting task, whichever result comes first.
private final class Reply: Sendable {
    private enum State {
        case new
        case waiting(CheckedContinuation<SpeechHelperLine, any Error>)
        case early(Result<SpeechHelperLine, any Error>)
        case done
    }
    private let state = OSAllocatedUnfairLock(initialState: State.new)

    func wait(_ continuation: CheckedContinuation<SpeechHelperLine, any Error>) {
        let early = state.withLock { state -> Result<SpeechHelperLine, any Error>? in
            if case .early(let result) = state {
                state = .done
                return result
            }
            state = .waiting(continuation)
            return nil
        }
        if let early { continuation.resume(with: early) }
    }

    func resume(_ result: Result<SpeechHelperLine, any Error>) {
        let continuation = state.withLock { state -> CheckedContinuation<SpeechHelperLine, any Error>? in
            switch state {
            case .new:
                state = .early(result)
                return nil
            case .waiting(let continuation):
                state = .done
                return continuation
            case .early, .done:
                return nil
            }
        }
        continuation?.resume(with: result)
    }
}

/// Reads lines from a pipe on a queue. Closes the pipe at its end.
private final class LineReader: @unchecked Sendable {
    private let file: Int32
    private let source: any DispatchSourceRead
    private var splitter: LineSplitter
    private let onLine: (Data) -> Void
    private let onEnd: () -> Void
    private var isOver = false

    init(
        _ file: Int32, longestLine: Int, on queue: DispatchQueue,
        onLine: @escaping (Data) -> Void, onEnd: @escaping () -> Void = {}
    ) {
        self.file = file
        self.onLine = onLine
        self.onEnd = onEnd
        splitter = LineSplitter(longestLine: longestLine)
        _ = fcntl(file, F_SETFL, O_NONBLOCK)
        source = DispatchSource.makeReadSource(fileDescriptor: file, queue: queue)
        source.setEventHandler { [weak self] in _ = self?.readSome() }
        source.setCancelHandler { Darwin.close(file) }
        source.resume()
    }

    deinit { source.cancel() }

    /// Reads what is there already.
    func readRest() {
        while readSome() {}
        end()
    }

    private func readSome() -> Bool {
        guard !isOver else { return false }
        var bytes = [UInt8](repeating: 0, count: 1 << 16)
        let count = read(file, &bytes, bytes.count)
        if count > 0 {
            splitter.add(Data(bytes[..<count])).forEach(onLine)
            return true
        }
        if count < 0, errno == EINTR { return true }
        if count < 0, errno == EAGAIN { return false }
        end()
        onEnd()
        return false
    }

    private func end() {
        guard !isOver else { return }
        isOver = true
        source.cancel()
    }
}

/// One end of a pipe. Closed when it is no longer used, unless someone took it.
private final class PipeEnd {
    private var file: Int32
    init(_ file: Int32) {
        self.file = file
        // No other program that the app starts may keep this pipe open.
        _ = fcntl(file, F_SETFD, FD_CLOEXEC)
    }
    var handle: FileHandle { FileHandle(fileDescriptor: file, closeOnDealloc: false) }
    func take() -> Int32 {
        defer { file = -1 }
        return file
    }
    deinit { if file >= 0 { Darwin.close(file) } }
}

private struct PipeEnds {
    let read: PipeEnd
    let write: PipeEnd
    init() throws {
        var files: [Int32] = [-1, -1]
        guard pipe(&files) == 0 else { throw POSIXError(POSIXError.Code(rawValue: errno) ?? .EMFILE) }
        read = PipeEnd(files[0])
        write = PipeEnd(files[1])
    }
}
