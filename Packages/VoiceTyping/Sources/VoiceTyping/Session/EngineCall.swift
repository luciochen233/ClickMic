import Foundation

/// A value that arrives once. The first one counts, whoever sends it.
@MainActor
final class Once<Value: Sendable> {
    private var result: Result<Value, any Error>?
    private var waiting: CheckedContinuation<Value, any Error>?

    /// False if there was a value already.
    @discardableResult
    func resolve(_ result: Result<Value, any Error>) -> Bool {
        guard self.result == nil else { return false }
        self.result = result
        waiting?.resume(with: result)
        waiting = nil
        return true
    }

    /// Waits for the value, but not after the task was cancelled. Can be called once.
    func value() async throws -> Value {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if let result {
                    continuation.resume(with: result)
                } else {
                    waiting = continuation
                }
            }
        } onCancel: {
            Task { @MainActor in self.resolve(.failure(CancellationError())) }
        }
    }
}

/// Calls an engine and stops waiting after the limit or a cancellation, also if the engine ignores both.
/// `late` gets a value that comes after that.
@MainActor
func callEngine<Value: Sendable>(
    limit: TimeInterval,
    late: @escaping @Sendable (Value) -> Void = { _ in },
    _ call: @escaping @Sendable () async throws -> Value
) async throws -> Value {
    let outcome = Once<Value>()
    let work = Task {
        do {
            let value = try await call()
            if !outcome.resolve(.success(value)) { late(value) }
        } catch is CancellationError {
            // Only counts if the engine gave up by itself. Otherwise there is an outcome already.
            outcome.resolve(.failure(SpeechEngineError.engineStopped))
        } catch {
            outcome.resolve(.failure(error))
        }
    }
    let clock = Task {
        try await Task.sleep(for: .seconds(limit))
        outcome.resolve(.failure(SpeechEngineError.timedOut))
    }
    defer {
        work.cancel()
        clock.cancel()
    }
    return try await outcome.value()
}
