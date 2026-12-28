import Foundation
import os

/// Live recognition with a speech helper. Ends when nobody holds it any more.
final class HelperLiveRecognition: LiveRecognition {
    private let session: HelperLiveSession
    init(_ session: HelperLiveSession) { self.session = session }
    deinit { session.abandon() }

    var updates: AsyncThrowingStream<LiveText, any Error> { session.updates }
    func append(_ audio: SpeechAudio) { session.append(audio) }
    func finish() { session.finish() }
    func cancel() { session.cancel() }
}

/// The part of a live recognition that goes on until the helper has delivered the last text.
final class HelperLiveSession: Sendable {
    private enum Phase { case open, finishing, over }
    private struct State {
        var phase = Phase.open
        var id = 0
        var text = LiveText()
        var duration: TimeInterval = 0
    }

    let updates: AsyncThrowingStream<LiveText, any Error>
    private let continuation: AsyncThrowingStream<LiveText, any Error>.Continuation
    private let connection: SpeechHelperConnection
    private let timeout: TimeInterval
    private let onEnd: @Sendable () -> Void
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// The caller sends `live.start` with `id`. `onEnd` is called once.
    init(connection: SpeechHelperConnection, timeout: TimeInterval, onEnd: @escaping @Sendable () -> Void) {
        self.connection = connection
        self.timeout = timeout
        self.onEnd = onEnd
        // Every text replaces the one before it.
        (updates, continuation) = AsyncThrowingStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = connection.addSession { [self] in received($0) }
        state.withLock { $0.id = id }
        continuation.onTermination = { [weak self] reason in
            // The task that was listening is gone.
            if case .cancelled = reason { self?.cancel() }
        }
    }

    var id: Int { state.withLock(\.id) }

    func append(_ audio: SpeechAudio) {
        let isOpen = state.withLock { state in
            guard state.phase == .open else { return false }
            state.duration += audio.duration
            return true
        }
        guard isOpen, !audio.samples.isEmpty else { return }
        connection.send(SpeechHelperRequest(.liveAudio, session: id), audio: audio)
    }

    func finish() {
        let duration = state.withLock { state -> TimeInterval? in
            guard state.phase == .open else { return nil }
            state.phase = .finishing
            return state.duration
        }
        guard let duration else { return }
        // The helper can be behind if a lot of sound came at once.
        connection.request(
            SpeechHelperRequest(.liveFinish, session: id), timeout: timeout + duration
        ) { [self] result in
            switch result {
            case .success:
                let last = state.withLock(\.text)
                if !last.open.isEmpty { continuation.yield(LiveText(settled: last.settled + last.open)) }
                end()
            case .failure(let error):
                end(error)
            }
        }
    }

    func cancel() {
        if end() { connection.send(SpeechHelperRequest(.liveCancel, session: id)) }
    }

    /// Nobody can append any more. The last text still comes if it was asked for.
    func abandon() {
        if state.withLock({ $0.phase == .open }) { cancel() }
    }

    private func received(_ event: SpeechHelperConnection.SessionEvent) {
        switch event {
        case .text(let text):
            let isWanted = state.withLock { state in
                state.text = text
                return state.phase != .over
            }
            if isWanted { continuation.yield(text) }
        case .failed(let error):
            end(error)
        }
    }

    @discardableResult
    private func end(_ error: SpeechEngineError? = nil) -> Bool {
        let isFirst = state.withLock { state in
            defer { state.phase = .over }
            return state.phase != .over
        }
        guard isFirst else { return false }
        connection.removeSession(id)
        continuation.finish(throwing: error)
        onEnd()
        return true
    }
}
